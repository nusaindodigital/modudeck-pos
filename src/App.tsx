import { useEffect, useState } from 'react'
import type { FormEvent } from 'react'
import type { Session } from '@supabase/supabase-js'
import { ArrowRight, BarChart3, Check, Eye, EyeOff, LockKeyhole, Mail, ShoppingBag, Store, Zap, LogOut, AlertCircle } from 'lucide-react'
import { isSupabaseConfigured, supabase } from './lib/supabase'

type Mode = 'login' | 'register'
type Workspace = { id: string; name: string; slug: string }
export default function App() {
  const [mode, setMode] = useState<Mode>('login')
  const [show, setShow] = useState(false)
  const [notice, setNotice] = useState('')
  const [busy, setBusy] = useState(false)
  const [session, setSession] = useState<Session | null>(null)
  const [workspace, setWorkspace] = useState<Workspace | null>(null)
  const [fullName, setFullName] = useState('')
  const [storeName, setStoreName] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')

  useEffect(() => {
    if (!supabase) return
    supabase.auth.getSession().then(({ data }) => setSession(data.session))
    const { data } = supabase.auth.onAuthStateChange((_event, next) => setSession(next))
    return () => data.subscription.unsubscribe()
  }, [])

  useEffect(() => {
    async function loadWorkspace() {
      if (!supabase || !session?.user) { setWorkspace(null); return }
      const { data } = await supabase.from('memberships').select('workspace:workspaces(id,name,slug)').eq('user_id', session.user.id).limit(1).maybeSingle()
      const value = data?.workspace
      if (value && !Array.isArray(value)) setWorkspace(value as Workspace)
    }
    void loadWorkspace()
  }, [session])

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase) return
    setBusy(true); setNotice('')
    try {
      if (mode === 'register') {
        const { data, error } = await supabase.auth.signUp({ email, password, options: { data: { full_name: fullName, store_name: storeName } } })
        if (error) throw error
        if (!data.session) setNotice('Pendaftaran diterima. Periksa email untuk konfirmasi, lalu masuk kembali.')
        else setNotice('Akun berhasil dibuat. Workspace toko sedang disiapkan.')
      } else {
        const { error } = await supabase.auth.signInWithPassword({ email, password })
        if (error) throw error
      }
    } catch (error) { setNotice(error instanceof Error ? error.message : 'Terjadi kesalahan. Coba lagi.') }
    finally { setBusy(false) }
  }

  async function resetPassword() {
    if (!supabase || !email) { setNotice('Isi alamat email terlebih dahulu.'); return }
    setBusy(true); setNotice('')
    const { error } = await supabase.auth.resetPasswordForEmail(email, { redirectTo: window.location.origin })
    setNotice(error ? error.message : 'Tautan pemulihan password telah dikirim jika email terdaftar.')
    setBusy(false)
  }

  async function signOut() { if (!supabase) return; await supabase.auth.signOut(); setWorkspace(null) }

  if (session) return <main className="shell"><header className="top"><a className="brand" href="/"><span className="mark"><ShoppingBag size={21}/></span>MODUDECK <i>POS</i></a><button className="logout" onClick={signOut}><LogOut size={16}/> Keluar</button></header><section className="welcome"><div className="eyebrow"><Check size={14}/> LOGIN BERHASIL</div><h1>Selamat datang.</h1><p>Akun <b>{session.user.email}</b> sudah masuk ke MODUDECK POS.</p><div className="workspace-card"><Store/><div><small>WORKSPACE TOKO</small><strong>{workspace?.name ?? 'Workspace belum ditemukan'}</strong><span>{workspace ? 'Akun pemilik toko siap digunakan.' : 'Jika baru mendaftar, jalankan schema database dan pastikan konfirmasi email selesai.'}</span></div></div><p className="muted">Fondasi autentikasi aktif. Dashboard operasional akan dibangun pada tahap berikutnya.</p></section></main>

  return <main className="shell"><header className="top"><a className="brand" href="/"><span className="mark"><ShoppingBag size={21}/></span>MODUDECK <i>POS</i></a><span className="tag"><b/> SIMPLE POS FOR EVERY BUSINESS</span></header><section className="hero"><div className="intro"><div className="eyebrow"><Zap size={14}/> KASIR PRAKTIS, BISNIS LEBIH TERATUR</div><h1>Jalankan bisnis.<br/><em>Tanpa ribet.</em></h1><p>Kelola penjualan, produk, dan toko dalam satu tempat. Mulai sederhana, berkembang kapan saja.</p><div className="perks"><div><Store/><span><strong>Semua toko dalam satu akun</strong><small>Kelola bisnis dengan lebih mudah</small></span></div><div><BarChart3/><span><strong>Laporan lebih jelas</strong><small>Pantau perkembangan penjualan</small></span></div><div><LockKeyhole/><span><strong>Akses sesuai peran</strong><small>Owner, admin, dan kasir</small></span></div></div><small className="footnote">Dibuat untuk pelaku usaha Indonesia · Harga dalam Rupiah</small></div><div className="auth"><div className="authbrand"><span className="mark"><ShoppingBag size={18}/></span> MODUDECK POS</div><div className="kicker">{mode==='login'?'SELAMAT DATANG KEMBALI':'MULAI LANGKAH PERTAMA'}</div><h2>{mode==='login'?'Masuk ke akun':'Buat akun bisnis'}</h2><p className="sub">{mode==='login'?'Masuk dan lanjutkan mengelola bisnismu.':'Daftarkan akun untuk mulai mengelola tokomu.'}</p><div className="tabs"><button className={mode==='login'?'active':''} onClick={()=>{setMode('login');setNotice('')}}>Masuk</button><button className={mode==='register'?'active':''} onClick={()=>{setMode('register');setNotice('')}}>Daftar</button></div>
  {!isSupabaseConfigured && <div className="setup"><AlertCircle size={17}/><span>Backend belum dikonfigurasi. Hubungkan project Supabase melalui environment variables sebelum login atau pendaftaran dapat digunakan.</span></div>}
  <form onSubmit={submit}>{mode==='register'&&<label>Nama pemilik usaha<div className="input"><Store/><input required value={fullName} onChange={e=>setFullName(e.target.value)} placeholder="Nama lengkap" autoComplete="name"/></div></label>}<label>Email<div className="input"><Mail/><input required type="email" value={email} onChange={e=>setEmail(e.target.value)} placeholder="nama@email.com" autoComplete="email"/></div></label>{mode==='register'&&<label>Nama toko<div className="input"><ShoppingBag/><input required value={storeName} onChange={e=>setStoreName(e.target.value)} placeholder="Contoh: Toko Berkah"/></div></label>}<label>Password<div className="input"><LockKeyhole/><input required minLength={8} value={password} onChange={e=>setPassword(e.target.value)} type={show?'text':'password'} placeholder="Minimal 8 karakter"/><button type="button" className="eye" onClick={()=>setShow(!show)} aria-label="Tampilkan password">{show?<EyeOff/>:<Eye/>}</button></div></label>{mode==='login'&&<button type="button" className="forgot" onClick={resetPassword}>Lupa password?</button>}<button className="submit" disabled={!isSupabaseConfigured||busy}>{busy?'Memproses...':mode==='login'?'Masuk ke dashboard':'Buat akun'} <ArrowRight size={17}/></button>{notice&&<p className="notice" role="status">{notice}</p>}</form><div className="secure"><LockKeyhole size={13}/> Akses akun dilindungi Supabase Auth.</div></div><div className="under"><Check size={14}/> Praktis digunakan di HP maupun komputer</div></section><footer><span>© 2026 MODUDECK POS</span><span>Simple tools. Better business.</span></footer></main>
}