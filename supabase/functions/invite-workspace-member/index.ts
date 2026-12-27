import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
}

const respond = (body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  })

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders })
  if (req.method !== "POST") return respond({ error: "Method not allowed." }, 405)

  const authHeader = req.headers.get("Authorization")
  if (!authHeader?.startsWith("Bearer ")) return respond({ error: "Sesi login diperlukan." }, 401)

  const supabaseUrl = Deno.env.get("SUPABASE_URL")
  // Keep the legacy service-role JWT for supabase-js adminClient.
  // The new sb_secret_ key is not a JWT; supabase-js would send it as
  // Authorization: Bearer and PostgreSQL triggers would not see service_role.
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    console.error("Missing legacy Supabase anon/service-role JWT environment variables.")
    return respond({ error: "Konfigurasi server belum lengkap: SUPABASE_ANON_KEY atau SUPABASE_SERVICE_ROLE_KEY tidak tersedia." }, 500)
  }

  const callerClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  })
  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const { data: userData, error: userError } = await callerClient.auth.getUser()
  if (userError || !userData.user) return respond({ error: "Sesi login tidak valid." }, 401)
  const callerId = userData.user.id

  // Service-role writes do not carry auth.uid() into PostgreSQL triggers.
  // Record the verified caller explicitly for membership changes.
  const recordMembershipAudit = async (membership: { id: string; workspace_id: string; user_id: string; role: string; created_at: string }) => {
    const { data: actorProfile } = await adminClient.from("profiles").select("full_name").eq("id", callerId).maybeSingle()
    const { error } = await adminClient.from("activity_audit_log").insert({
      workspace_id: membership.workspace_id,
      table_name: "memberships",
      record_id: membership.id,
      action: "INSERT",
      actor_id: callerId,
      actor_name_snapshot: actorProfile?.full_name ?? userData.user.email ?? "Pengguna",
      old_data: null,
      new_data: membership,
    })
    return error
  }

  let body: { action?: string; workspace_id?: string; user_id?: string; email?: string; full_name?: string; role?: string; password?: string }
  try {
    body = await req.json()
  } catch {
    return respond({ error: "Isi permintaan tidak valid." }, 400)
  }

  const workspaceId = body.workspace_id?.trim()
  const email = body.email?.trim().toLowerCase()
  const fullName = body.full_name?.trim() ?? ""
  const role = body.role
  const action = body.action ?? "invite"

  if (!workspaceId) {
    return respond({ error: "Workspace wajib diisi." }, 400)
  }
  if (!["list_members", "update_member", "reset_password"].includes(action) && (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))) {
    return respond({ error: "Alamat email yang valid wajib diisi." }, 400)
  }
  if (!["list_members", "update_member", "reset_password"].includes(action) && !["admin", "hrd", "finance", "cashier", "warehouse"].includes(role ?? "")) {
    return respond({ error: "Role undangan tidak valid." }, 400)
  }

  const { data: callerMembership, error: membershipError } = await adminClient
    .from("memberships")
    .select("workspace_id,user_id,role")
    .eq("workspace_id", workspaceId)
    .eq("user_id", callerId)
    .maybeSingle()

  console.log("invite_membership_check", {
    workspaceId,
    callerId,
    found: Boolean(callerMembership),
    role: callerMembership?.role ?? null,
    dbErrorCode: membershipError?.code ?? null,
    dbError: membershipError?.message ?? null,
  })

  if (membershipError) {
    console.error("membership_lookup_failed", { code: membershipError.code, message: membershipError.message })
    return respond({ error: "Pemeriksaan keanggotaan gagal di database.", detail: membershipError.message, code: membershipError.code }, 500)
  }
  if (!callerMembership) {
    console.warn("membership_not_found", { workspaceId, callerId })
    return respond({ error: "Akun Owner tidak ditemukan pada workspace yang dikirim aplikasi.", detail: "Tidak ada baris membership yang cocok untuk workspace_id dan user_id tersebut." }, 403)
  }
  if (!["owner", "admin"].includes(callerMembership.role)) {
    return respond({ error: "Hanya Owner atau Admin yang dapat mengundang anggota." }, 403)
  }
  if (callerMembership.role === "admin" && !["cashier", "warehouse"].includes(role ?? "")) {
    return respond({ error: "Admin hanya dapat mengundang Kasir atau Gudang. Penunjukan Admin, HRD, dan Finance hanya dapat dilakukan Owner." }, 403)
  }

  if (action === "list_members") {
    if (callerMembership.role !== "owner") {
      return respond({ error: "Hanya Owner yang dapat melihat email anggota." }, 403)
    }
    const { data: workspaceMembers, error: membersError } = await adminClient
      .from("memberships")
      .select("user_id")
      .eq("workspace_id", workspaceId)
    if (membersError) return respond({ error: "Gagal mengambil daftar anggota.", detail: membersError.message }, 500)
    const memberIds = (workspaceMembers ?? []).map((member) => member.user_id)
    const emails: Record<string, string> = {}
    for (let page = 1; page <= 20; page++) {
      const { data: usersPage, error: usersError } = await adminClient.auth.admin.listUsers({ page, perPage: 1000 })
      if (usersError) return respond({ error: "Gagal mengambil email akun.", detail: usersError.message }, 500)
      for (const account of usersPage.users) {
        if (memberIds.includes(account.id) && account.email) emails[account.id] = account.email
      }
      if (usersPage.users.length < 1000 || memberIds.every((id) => emails[id])) break
    }
    return respond({ success: true, emails })
  }

  if (action === "reset_password") {
    if (callerMembership.role !== "owner") {
      return respond({ error: "Hanya Owner yang dapat mengirim tautan reset password." }, 403)
    }
    const targetUserId = body.user_id?.trim()
    if (!targetUserId || targetUserId === callerId) {
      return respond({ error: "Pilih anggota selain akun Owner." }, 400)
    }
    const { data: targetMembership, error: targetError } = await adminClient
      .from("memberships")
      .select("user_id,role")
      .eq("workspace_id", workspaceId)
      .eq("user_id", targetUserId)
      .maybeSingle()
    if (targetError) return respond({ error: "Gagal memeriksa anggota.", detail: targetError.message }, 500)
    if (!targetMembership || targetMembership.role === "owner") {
      return respond({ error: "Anggota tidak ditemukan atau tidak dapat diubah." }, 404)
    }
    let targetEmail = ""
    for (let page = 1; page <= 20 && !targetEmail; page++) {
      const { data: usersPage, error: usersError } = await adminClient.auth.admin.listUsers({ page, perPage: 1000 })
      if (usersError) return respond({ error: "Gagal mengambil email anggota.", detail: usersError.message }, 500)
      targetEmail = usersPage.users.find((account) => account.id === targetUserId)?.email ?? ""
      if (usersPage.users.length < 1000) break
    }
    if (!targetEmail) return respond({ error: "Email login anggota tidak ditemukan." }, 404)
    const redirectTo = Deno.env.get("APP_SITE_URL") ?? "https://modudeck-pos-cy32.netlify.app"
    const { error: resetError } = await callerClient.auth.resetPasswordForEmail(targetEmail, { redirectTo })
    if (resetError) return respond({ error: "Tautan reset password gagal dikirim.", detail: resetError.message }, 500)
    console.log("member_password_reset_requested", { workspaceId, actorId: callerId, targetUserId })
    return respond({ success: true, message: "Tautan reset password dikirim ke email anggota." })
  }

  if (action === "update_member") {
    if (callerMembership.role !== "owner") {
      return respond({ error: "Hanya Owner yang dapat mengubah profil dan role anggota." }, 403)
    }
    const targetUserId = body.user_id?.trim()
    const nextName = body.full_name?.trim() ?? ""
    const nextRole = body.role
    if (!targetUserId || !nextName || nextName.length > 120) {
      return respond({ error: "User ID dan nama lengkap wajib diisi (maksimal 120 karakter)." }, 400)
    }
    if (!["admin", "hrd", "finance", "cashier", "warehouse"].includes(nextRole ?? "")) {
      return respond({ error: "Role anggota tidak valid. Role Owner tidak dapat diberikan melalui fitur ini." }, 400)
    }
    const { data: targetMembership, error: targetError } = await adminClient
      .from("memberships")
      .select("id,workspace_id,user_id,role,created_at")
      .eq("workspace_id", workspaceId)
      .eq("user_id", targetUserId)
      .maybeSingle()
    if (targetError) return respond({ error: "Gagal memeriksa anggota.", detail: targetError.message }, 500)
    if (!targetMembership) return respond({ error: "Anggota tidak ditemukan pada workspace ini." }, 404)
    if (targetMembership.role === "owner" || targetUserId === callerId) {
      return respond({ error: "Akun Owner tidak dapat diubah melalui menu anggota." }, 403)
    }
    const { data: actorProfile } = await adminClient.from("profiles").select("full_name").eq("id", callerId).maybeSingle()
    const { data: targetProfile } = await adminClient.from("profiles").select("full_name").eq("id", targetUserId).maybeSingle()
    const oldName = targetProfile?.full_name ?? ""
    const oldRole = targetMembership.role
    const { error: profileError } = await adminClient.from("profiles").update({ full_name: nextName, updated_at: new Date().toISOString() }).eq("id", targetUserId)
    if (profileError) return respond({ error: "Gagal memperbarui nama anggota.", detail: profileError.message }, 500)
    const { error: metadataError } = await adminClient.auth.admin.updateUserById(targetUserId, { user_metadata: { full_name: nextName } })
    if (metadataError) {
      await adminClient.from("profiles").update({ full_name: oldName }).eq("id", targetUserId)
      return respond({ error: "Nama profil gagal disinkronkan ke akun login.", detail: metadataError.message }, 500)
    }
    const { data: updatedMembership, error: roleError } = await adminClient.from("memberships")
      .update({ role: nextRole })
      .eq("id", targetMembership.id)
      .select("id,workspace_id,user_id,role,created_at")
      .single()
    if (roleError || !updatedMembership) {
      await adminClient.from("profiles").update({ full_name: oldName }).eq("id", targetUserId)
      await adminClient.auth.admin.updateUserById(targetUserId, { user_metadata: { full_name: oldName } })
      return respond({ error: "Gagal memperbarui role anggota.", detail: roleError?.message ?? "Data anggota tidak dikembalikan." }, 500)
    }
    const { error: auditError } = await adminClient.from("activity_audit_log").insert({
      workspace_id: workspaceId,
      table_name: "memberships",
      record_id: targetMembership.id,
      action: "UPDATE",
      actor_id: callerId,
      actor_name_snapshot: actorProfile?.full_name ?? userData.user.email ?? "Owner",
      old_data: { ...targetMembership, full_name: oldName },
      new_data: { ...updatedMembership, full_name: nextName },
    })
    if (auditError) {
      console.error("member_update_audit_failed", { code: auditError.code, message: auditError.message })
      return respond({ error: "Profil dan role berubah, tetapi pencatatan audit gagal. Hubungi administrator sebelum perubahan berikutnya.", detail: auditError.message }, 500)
    }
    return respond({ success: true, message: "Nama dan role anggota berhasil diperbarui." })
  }

  if (action === "create") {
    if (callerMembership.role !== "owner") {
      return respond({ error: "Hanya Owner yang dapat membuat akun langsung." }, 403)
    }
    const password = body.password ?? ""
    if (password.length < 12) {
      return respond({ error: "Password awal minimal 12 karakter." }, 400)
    }

    const { data: created, error: createError } = await adminClient.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: fullName },
    })
    if (createError || !created.user) {
      return respond({ error: createError?.message ?? "Akun gagal dibuat." }, 400)
    }

    const { data: membership, error: membershipInsertError } = await adminClient.from("memberships").insert({
      workspace_id: workspaceId,
      user_id: created.user.id,
      role,
    }).select("id,workspace_id,user_id,role,created_at").single()
    if (membershipInsertError || !membership) {
      await adminClient.auth.admin.deleteUser(created.user.id)
      return respond({ error: "Akun tidak jadi dibuat karena keanggotaan workspace gagal disimpan. Perubahan akun sudah dibatalkan.", detail: membershipInsertError?.message ?? "Data keanggotaan tidak dikembalikan." }, 500)
    }
    const auditError = await recordMembershipAudit(membership)
    if (auditError) {
      await adminClient.from("memberships").delete().eq("id", membership.id)
      await adminClient.auth.admin.deleteUser(created.user.id)
      console.error("membership_audit_failed", { code: auditError.code, message: auditError.message })
      return respond({ error: "Akun dibatalkan karena riwayat aktivitas gagal dicatat.", detail: auditError.message }, 500)
    }

    return respond({
      success: true,
      created_email: email,
      role,
      message: "Akun berhasil dibuat dan dapat langsung login menggunakan email serta password awal.",
    })
  }

  if (action !== "invite") return respond({ error: "Jenis proses tidak dikenal." }, 400)

  const { data: existingUsers, error: listError } = await adminClient.auth.admin.listUsers({
    page: 1,
    perPage: 1000,
  })
  if (listError) return respond({ error: "Tidak dapat memeriksa akun tujuan saat ini." }, 500)

  const existingUser = existingUsers.users.find((user) => user.email?.toLowerCase() === email)
  if (existingUser) {
    const { data: existingMembership, error: existingMembershipError } = await adminClient
      .from("memberships")
      .select("id")
      .eq("workspace_id", workspaceId)
      .eq("user_id", existingUser.id)
      .maybeSingle()
    if (existingMembershipError) return respond({ error: "Gagal memeriksa keanggotaan." }, 500)
    if (existingMembership) return respond({ error: "Email tersebut sudah menjadi anggota workspace ini." }, 409)
    return respond({ error: "Email sudah terdaftar di Supabase. Untuk keamanan, undangan akun yang sudah ada belum didukung. Minta pengguna masuk terlebih dahulu; fitur tambah akun terdaftar akan disediakan melalui alur terverifikasi." }, 409)
  }

  const redirectTo = Deno.env.get("APP_SITE_URL") ?? "https://modudeck-pos-o4f7.netlify.app"
  const { data: invited, error: inviteError } = await adminClient.auth.admin.inviteUserByEmail(email, {
    redirectTo,
    data: { full_name: fullName },
  })
  if (inviteError || !invited.user) {
    return respond({ error: inviteError?.message ?? "Undangan email gagal dibuat." }, 400)
  }

  const { data: membership, error: insertError } = await adminClient.from("memberships").insert({
    workspace_id: workspaceId,
    user_id: invited.user.id,
    role,
  }).select("id,workspace_id,user_id,role,created_at").single()
  if (insertError || !membership) {
    return respond({
      error: "Email undangan sudah dikirim, tetapi penambahan anggota gagal. Hubungi Owner sebelum mengirim undangan ulang.",
      invited_user_id: invited.user.id,
      detail: insertError?.message ?? "Data keanggotaan tidak dikembalikan.",
    }, 500)
  }
  const auditError = await recordMembershipAudit(membership)
  if (auditError) {
    await adminClient.from("memberships").delete().eq("id", membership.id)
    await adminClient.auth.admin.deleteUser(invited.user.id)
    console.error("membership_audit_failed", { code: auditError.code, message: auditError.message })
    return respond({ error: "Undangan dibatalkan karena riwayat aktivitas gagal dicatat.", detail: auditError.message }, 500)
  }

  return respond({
    success: true,
    invited_email: email,
    role,
    message: "Undangan berhasil dikirim. Anggota akan aktif setelah menyelesaikan proses undangan melalui email.",
  })
})
