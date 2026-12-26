import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"

const corsHeaders = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_SITE_URL") ?? "https://modudeck-pos-o4f7.netlify.app",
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
  // Supabase's current Edge Runtime injects named key dictionaries.
  // Prefer the current publishable/secret keys; retain legacy fallback during migration.
  const publishableKeys = JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") ?? "{}")
  const secretKeys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}")
  const anonKey = publishableKeys.default ?? Deno.env.get("SUPABASE_ANON_KEY")
  const serviceRoleKey = secretKeys.default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    console.error("Missing Supabase URL or publishable/secret API key configuration.")
    return respond({ error: "Konfigurasi fungsi server belum lengkap. Periksa default API keys Supabase." }, 500)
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

  let body: { action?: string; workspace_id?: string; email?: string; full_name?: string; role?: string; password?: string }
  try {
    body = await req.json()
  } catch {
    return respond({ error: "Isi permintaan tidak valid." }, 400)
  }

  const workspaceId = body.workspace_id?.trim()
  const email = body.email?.trim().toLowerCase()
  const fullName = body.full_name?.trim() ?? ""
  const role = body.role

  if (!workspaceId || !email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    return respond({ error: "Workspace dan alamat email yang valid wajib diisi." }, 400)
  }
  if (!["admin", "cashier", "warehouse"].includes(role ?? "")) {
    return respond({ error: "Role undangan tidak valid." }, 400)
  }

  const { data: callerMembership, error: membershipError } = await adminClient
    .from("memberships")
    .select("role")
    .eq("workspace_id", workspaceId)
    .eq("user_id", callerId)
    .maybeSingle()

  if (membershipError || !callerMembership) return respond({ error: "Anda bukan anggota workspace ini." }, 403)
  if (!["owner", "admin"].includes(callerMembership.role)) {
    return respond({ error: "Hanya Owner atau Admin yang dapat mengundang anggota." }, 403)
  }
  if (callerMembership.role === "admin" && role === "admin") {
    return respond({ error: "Admin hanya dapat mengundang Kasir atau Gudang. Penunjukan Admin hanya dapat dilakukan Owner." }, 403)
  }

  const action = body.action ?? "invite"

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

    const { error: membershipInsertError } = await adminClient.from("memberships").insert({
      workspace_id: workspaceId,
      user_id: created.user.id,
      role,
    })
    if (membershipInsertError) {
      await adminClient.auth.admin.deleteUser(created.user.id)
      return respond({ error: "Akun tidak jadi dibuat karena keanggotaan workspace gagal disimpan. Perubahan akun sudah dibatalkan.", detail: membershipInsertError.message }, 500)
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

  const { error: insertError } = await adminClient.from("memberships").insert({
    workspace_id: workspaceId,
    user_id: invited.user.id,
    role,
  })
  if (insertError) {
    return respond({
      error: "Email undangan sudah dikirim, tetapi penambahan anggota gagal. Hubungi Owner sebelum mengirim undangan ulang.",
      invited_user_id: invited.user.id,
      detail: insertError.message,
    }, 500)
  }

  return respond({
    success: true,
    invited_email: email,
    role,
    message: "Undangan berhasil dikirim. Anggota akan aktif setelah menyelesaikan proses undangan melalui email.",
  })
})
