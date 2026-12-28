import { useCallback, useEffect, useMemo, useState } from 'react'
import type { FormEvent } from 'react'
import type { Session } from '@supabase/supabase-js'
import {
  Activity, ArrowDownRight, ArrowRight, BarChart3, Bell, Boxes, Check, ChevronDown, Clock, ReceiptText, BookOpen,
  CircleDollarSign, ClipboardList, Eye, EyeOff, Home, LayoutDashboard, LockKeyhole,
  LogOut, Mail, Menu, Package, Plus, Search, Settings, ShoppingBag, ShoppingCart,
  Store, Trash2, TrendingUp, Users, Wallet, X, Zap, Pencil, AlertCircle
} from 'lucide-react'
import { isSupabaseConfigured, supabase } from './lib/supabase'

type Mode = 'login' | 'register'
type Page = 'dashboard' | 'products' | 'cashier' | 'users' | 'reports' | 'shifts' | 'expenses' | 'hr' | 'payroll' | 'accounting' | 'audit' | 'settings'
type Workspace = { id: string; name: string; slug: string; logo_url: string | null; banner_url: string | null; tagline: string | null; business_type: string; address: string | null; phone: string | null; primary_color: string; accent_color: string }
type Product = { id: string; workspace_id: string; name: string; sku: string | null; category: string | null; price: number; cost: number; stock: number; image_url?: string | null; is_active: boolean; created_at: string }
type Member = { id: string; role: string; user_id: string; created_at: string }
type Sale = { id: string; invoice_no: string; subtotal: number; discount: number; total: number; payment_method: string; paid_amount: number; change_amount: number; created_at: string; status: 'completed'|'voided'; void_reason: string|null }
type SaleItem = { sale_id: string; product_name: string; quantity: number; unit_price: number; unit_cost: number; line_total: number }
type Shift = { id: string; opened_at: string; opening_cash: number; status: 'open'|'closed'; closed_at: string|null; counted_cash: number|null; expected_cash: number|null; cash_difference: number|null }
type Expense = { id: string; category: string; description: string; amount: number; payment_method: string; expense_date: string; created_at: string; shift_id: string|null; status: 'active'|'voided'; void_reason: string|null }
type ActivityAudit = { id: string; table_name: string; record_id: string; action: 'INSERT'|'UPDATE'|'DELETE'; actor_id: string|null; actor_name_snapshot?: string|null; occurred_at: string; old_data: Record<string, unknown>|null; new_data: Record<string, unknown>|null }
type ActorProfile = { id: string; full_name: string }
type Account = { id: string; code: string; name: string; account_type: 'asset'|'liability'|'equity'|'revenue'|'expense'; normal_balance: 'debit'|'credit'; is_system: boolean; is_active: boolean }
type JournalEntry = { id: string; entry_no: string; entry_date: string; description: string; source_type: string|null; status: 'draft'|'posted'|'reversed'; created_at: string }
type AccountingBalance = { account_id:string; account_code:string; account_name:string; account_type:Account['account_type']; normal_balance:Account['normal_balance']; opening_debit:number; opening_credit:number; period_debit:number; period_credit:number; closing_debit:number; closing_credit:number }
type GeneralLedgerLine = { entry_date:string; entry_no:string; journal_description:string; source_type:string|null; line_description:string|null; debit:number; credit:number; running_balance:number }
type AccountingPeriod = { id:string; period_code:string; period_start:string; period_end:string; status:'open'|'closed'; notes:string|null; created_at:string; closed_at:string|null }
type BankReconciliation = { id:string; account_id:string; period_start:string; period_end:string; statement_opening_balance:number; statement_closing_balance:number; status:'draft'|'reconciled'; created_at:string; reconciled_at:string|null }
type BankStatementLine = { id:string; transaction_date:string; description:string; reference:string|null; statement_debit:number; statement_credit:number; matched_journal_line_id:string|null }
type BankReconciliationCandidate = { journal_line_id:string; entry_date:string; entry_no:string; description:string; debit:number; credit:number; is_matched:boolean }
type BankMatchSuggestion = { candidate:BankReconciliationCandidate; score:number; reasons:string[] }
type PayrollAccountingSetting = { workspace_id:string; payroll_payable_account_id:string }
type PayrollAccountingMapping = { id:string; item_type:'earning'|'deduction'; item_code:string; account_id:string }
type PaymentAccountMapping = { id:string; payment_method:'cash'|'qris'|'transfer'|'debit'; account_id:string }
type ExpenseAccountMapping = { id:string; category_key:string; account_id:string }
type HrEmployee = { id: string; employee_code: string; full_name: string; email: string|null; phone: string|null; department: string|null; position: string|null; employment_status: 'active'|'inactive'|'resigned'; hire_date: string|null; notes: string|null }
type HrAttendance = { id:string; employee_id:string; attendance_date:string; status:'present'|'late'|'absent'|'sick'|'permission'|'leave'; check_in_at:string|null; check_out_at:string|null; note:string|null }
type HrLeave = { id:string; employee_id:string; leave_type:'annual'|'sick'|'permission'|'unpaid'|'other'; start_date:string; end_date:string; reason:string; status:'pending'|'approved'|'rejected'|'cancelled'; decision_note:string|null }
type HrOvertime = { id:string; employee_id:string; overtime_date:string; start_at:string; end_at:string; minutes:number; reason:string; status:'pending'|'approved'|'rejected'|'cancelled'; decision_note:string|null }
type PayrollEmployee = { employee_id:string; employee_code:string; full_name:string; employment_status:'active'|'inactive'|'resigned'; base_salary:number }
type HrEmployeeCompensation = { id:string; employee_id:string; base_salary:number; effective_from:string; effective_to:string|null; notes:string|null; created_at:string }
type HrPayrollPeriod = { id:string; period_code:string; period_start:string; period_end:string; status:'draft'|'review'|'approved'|'paid'|'void'; notes:string|null; created_at:string; reviewed_entry_count?:number|null; reviewed_net_amount?:number|null; reviewed_by?:string|null; approved_by?:string|null; paid_by?:string|null; paid_at?:string|null; journal_entry_id?:string|null }
type HrPayrollEntry = { id:string; payroll_period_id:string; employee_id:string; employee_code_snapshot:string; employee_name_snapshot:string; base_salary_snapshot:number; gross_amount:number; deduction_amount:number; net_amount:number; calculation_status:'manual_draft'|'calculated'|'reviewed'|'approved'|'paid'|'void' }
type HrPayrollItem = { id:string; payroll_entry_id:string; item_type:'earning'|'deduction'; item_code:string; item_label:string; amount:number; source:'manual'|'attendance'|'overtime'|'statutory'|'system'; notes:string|null }
type HrPayrollItemDraft = { item_type:'earning'|'deduction'; item_code:string; item_label:string; amount:string; source:'manual'|'attendance'|'overtime'|'statutory'|'system'; notes:string }
type HrPayrollAuditEvent = { id:string; payroll_period_id:string; event_type:'submitted'|'approved'|'paid'|'voided'; from_status:string; to_status:string; actor_id:string|null; occurred_at:string; details:Record<string,unknown> }
type BankCsvParsedRow = { row_number:number; transaction_date:string; description:string; reference:string|null; debit:number; credit:number }
const parseCsvMatrix = (source:string):string[][] => {
  const first=(source.split(/\r?\n/,1)[0]||'')
  const delimiter=[';',',','\t'].map(d=>({d,n:first.split(d).length})).sort((a,b)=>b.n-a.n)[0].d
  const rows:string[][]=[];let row:string[]=[];let cell='';let quoted=false
  for(let i=0;i<source.length;i++){const c=source[i];if(c==='"'){if(quoted&&source[i+1]==='"'){cell+='"';i++}else quoted=!quoted}
    else if(c===delimiter&&!quoted){row.push(cell.trim());cell=''}
    else if((c==='\n'||c==='\r')&&!quoted){if(c==='\r'&&source[i+1]==='\n')i++;row.push(cell.trim());cell='';if(row.some(x=>x!==''))rows.push(row);row=[]}
    else cell+=c}
  if(cell!==''||row.length){row.push(cell.trim());if(row.some(x=>x!==''))rows.push(row)}return rows
}
const parseBankCsvDate=(v:string):string=>{const s=v.trim();if(/^\d{4}-\d{2}-\d{2}$/.test(s))return s;const m=s.match(/^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{4})$/);if(!m)return '';const d=+m[1],mo=+m[2],y=+m[3],dt=new Date(Date.UTC(y,mo-1,d));return dt.getUTCFullYear()===y&&dt.getUTCMonth()===mo-1&&dt.getUTCDate()===d?y+'-'+String(mo).padStart(2,'0')+'-'+String(d).padStart(2,'0'):''}
const parseBankCsvAmount=(v:string):number=>{let s=v.trim().replace(/\s|Rp\.?/gi,'');const neg=s.startsWith('-')||(/^\(.+\)$/.test(s));s=s.replace(/[()\-]/g,'').replace(/[^\d,.]/g,'');const c=s.lastIndexOf(','),d=s.lastIndexOf('.');if(c>=0&&d>=0){const x=Math.max(c,d);s=s.slice(0,x).replace(/[,.]/g,'')+'.'+s.slice(x+1).replace(/[,.]/g,'')}else if(c>=0){const n=s.length-c-1;s=n>0&&n<=2?s.slice(0,c).replace(/,/g,'')+'.'+s.slice(c+1):s.replace(/,/g,'')}else if(d>=0){const n=s.length-d-1;s=n>0&&n<=2?s.slice(0,d).replace(/\./g,'')+'.'+s.slice(d+1):s.replace(/\./g,'')}const a=Number(s);return Number.isFinite(a)?(neg?-a:a):NaN}
const localDateValue = (date: Date) => { const year = date.getFullYear(); const month = String(date.getMonth() + 1).padStart(2, '0'); const day = String(date.getDate()).padStart(2, '0'); return `${year}-${month}-${day}` }
const monthStartValue = () => { const now = new Date(); return localDateValue(new Date(now.getFullYear(), now.getMonth(), 1)) }
const money = (n: number) => new Intl.NumberFormat('id-ID', { style: 'currency', currency: 'IDR', maximumFractionDigits: 0 }).format(n || 0)
const auditRecordLabel = (row: ActivityAudit) => {
  const data = row.new_data || row.old_data || {}
  const candidates = [data.name, data.invoice_no, data.description, data.category, data.slug]
  const label = candidates.find(value => typeof value === 'string' && value.trim())
  return label ? String(label) : row.record_id
}
const auditChangedFields = (row: ActivityAudit) => {
  const before = row.old_data || {}
  const after = row.new_data || {}
  const keys = Array.from(new Set([...Object.keys(before), ...Object.keys(after)]))
    .filter(key => !['id', 'workspace_id', 'created_at', 'updated_at'].includes(key))
  if (row.action === 'INSERT') return keys.filter(key => key in after).map(key => ({ key, before: null, after: after[key] }))
  if (row.action === 'DELETE') return keys.filter(key => key in before).map(key => ({ key, before: before[key], after: null }))
  return keys.filter(key => JSON.stringify(before[key]) !== JSON.stringify(after[key]))
    .map(key => ({ key, before: before[key], after: after[key] }))
}
const auditValue = (value: unknown) => value === null || value === undefined ? '—' : typeof value === 'object' ? JSON.stringify(value) : String(value)
const canAccessPage = (role: string, page: Page) => {
  if (role === 'owner' || role === 'admin') return true
  if (role === 'hrd') return page === 'hr'
  if (role === 'finance') return page === 'payroll'
  if (role === 'cashier') return ['cashier', 'products', 'shifts', 'expenses'].includes(page)
  if (role === 'warehouse') return page === 'products'
  return page === 'dashboard'
}
const nav = [
  { id: 'dashboard' as Page, label: 'Dashboard', icon: LayoutDashboard },
  { id: 'cashier' as Page, label: 'Kasir', icon: ShoppingCart },
  { id: 'products' as Page, label: 'Produk', icon: Package },
  { id: 'users' as Page, label: 'Pengguna', icon: Users },
  { id: 'reports' as Page, label: 'Laporan', icon: BarChart3 },
  { id: 'shifts' as Page, label: 'Shift kasir', icon: Clock },
  { id: 'expenses' as Page, label: 'Pengeluaran', icon: ReceiptText },
  { id: 'hr' as Page, label: 'HRD & Pegawai', icon: Users },
  { id: 'payroll' as Page, label: 'Payroll', icon: Wallet },
  { id: 'accounting' as Page, label: 'Akuntansi', icon: BookOpen },
  { id: 'audit' as Page, label: 'Riwayat aktivitas', icon: ClipboardList },
  { id: 'settings' as Page, label: 'Pengaturan', icon: Settings },
]
export default function App() {
  const [mode, setMode] = useState<Mode>('login')
  const [show, setShow] = useState(false)
  const [notice, setNotice] = useState('')
  const [busy, setBusy] = useState(false)
  const [session, setSession] = useState<Session | null>(null)
  const [workspace, setWorkspace] = useState<Workspace | null>(null)
  const [workspaceOptions, setWorkspaceOptions] = useState<Workspace[]>([])
  const [workspaceRoles, setWorkspaceRoles] = useState<Record<string, string>>({})
  const [workspaceNameDraft, setWorkspaceNameDraft] = useState('')
  const [workspaceSaving, setWorkspaceSaving] = useState(false)
  const [workspaceMessage, setWorkspaceMessage] = useState('')
  const [brandingSaving, setBrandingSaving] = useState(false)
  const [brandingDraft, setBrandingDraft] = useState({ logo_url: '', banner_url: '', tagline: '', business_type: 'general', address: '', phone: '', primary_color: '#166534', accent_color: '#84cc16' })
  const [fullName, setFullName] = useState('')
  const [storeName, setStoreName] = useState('')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [page, setPage] = useState<Page>('dashboard')
  const [products, setProducts] = useState<Product[]>([])
  const [members, setMembers] = useState<Member[]>([])
  const [memberEmails, setMemberEmails] = useState<Record<string, string>>({})
  const [sales, setSales] = useState<Sale[]>([])
  const [saleItems, setSaleItems] = useState<SaleItem[]>([])
  const [activeShift, setActiveShift] = useState<Shift | null>(null)
  const [shifts, setShifts] = useState<Shift[]>([])
  const [expenses, setExpenses] = useState<Expense[]>([])
  const [activityAudit, setActivityAudit] = useState<ActivityAudit[]>([])
  const [accounts, setAccounts] = useState<Account[]>([])
  const [journalEntries, setJournalEntries] = useState<JournalEntry[]>([])
  const [accountingBalances, setAccountingBalances] = useState<AccountingBalance[]>([])
  const [selectedLedgerAccountId, setSelectedLedgerAccountId] = useState('')
  const [generalLedgerLines, setGeneralLedgerLines] = useState<GeneralLedgerLine[]>([])
  const [generalLedgerLoading, setGeneralLedgerLoading] = useState(false)
  const [accountingPeriods, setAccountingPeriods] = useState<AccountingPeriod[]>([])
  const [accountingPeriodForm, setAccountingPeriodForm] = useState({period_code:monthStartValue().slice(0,7),period_start:monthStartValue(),period_end:localDateValue(new Date()),notes:''})
  const [periodActionReason, setPeriodActionReason] = useState('')
  const [periodSaving, setPeriodSaving] = useState(false)
  const [bankReconciliations, setBankReconciliations] = useState<BankReconciliation[]>([])
  const [selectedBankReconciliationId, setSelectedBankReconciliationId] = useState('')
  const [bankStatementLines, setBankStatementLines] = useState<BankStatementLine[]>([])
  const [bankReconciliationCandidates, setBankReconciliationCandidates] = useState<BankReconciliationCandidate[]>([])
  const [bankCandidateSelection, setBankCandidateSelection] = useState<Record<string,string>>({})
  const [bankSuggestionExpanded, setBankSuggestionExpanded] = useState<Record<string,boolean>>({})
  const [bankReconciliationForm, setBankReconciliationForm] = useState({account_id:'',period_start:monthStartValue(),period_end:localDateValue(new Date()),opening_balance:'0',closing_balance:'0'})
  const [bankStatementForm, setBankStatementForm] = useState({transaction_date:localDateValue(new Date()),description:'',reference:'',debit:'0',credit:'0'})
  const [bankReconciliationSaving, setBankReconciliationSaving] = useState(false)
  const [bankLineSaving, setBankLineSaving] = useState(false)
  const [bankCsvFile,setBankCsvFile]=useState<File|null>(null)
  const [bankCsvHeaders,setBankCsvHeaders]=useState<string[]>([])
  const [bankCsvRecords,setBankCsvRecords]=useState<string[][]>([])
  const [bankCsvMapping,setBankCsvMapping]=useState({date:'',description:'',reference:'',debit:'',credit:''})
  const [bankCsvSaving,setBankCsvSaving]=useState(false)
  const bankCsvPreview=useMemo(()=>bankCsvRecords.map((row,index):BankCsvParsedRow|null=>{
    const col=(key:keyof typeof bankCsvMapping)=>bankCsvHeaders.indexOf(bankCsvMapping[key])
    const date=parseBankCsvDate(row[col('date')]||''),description=(row[col('description')]||'').trim()
    const reference=(row[col('reference')]||'').trim()||null,debit=parseBankCsvAmount(row[col('debit')]||'0'),credit=parseBankCsvAmount(row[col('credit')]||'0')
    if(!date||!description||!Number.isFinite(debit)||!Number.isFinite(credit)||debit<0||credit<0||((debit>0)===(credit>0)))return null
    return {row_number:index+2,transaction_date:date,description,reference,debit,credit}
  }),[bankCsvRecords,bankCsvHeaders,bankCsvMapping])


  const normalizeBankMatchText=(value:string)=>value.normalize('NFKD').replace(/[\u0300-\u036f]/g,'').toLocaleLowerCase('id-ID').replace(/[^a-z0-9]+/g,' ').trim()
  const bankMatchTokens=(value:string)=>normalizeBankMatchText(value).split(/\s+/).filter(token=>token.length>1&&!['transfer','trx','transaksi','payment','pembayaran','bank','mobile','online','debit','kredit','credit'].includes(token))
  const bankDateDistance=(a:string,b:string)=>Math.abs(Date.parse(a+'T00:00:00Z')-Date.parse(b+'T00:00:00Z'))/86400000
  const getBankMatchSuggestions=(line:BankStatementLine):BankMatchSuggestion[]=>{
    const bankAmount=Number(line.statement_debit)>0?Number(line.statement_debit):Number(line.statement_credit)
    const moneyIn=Number(line.statement_credit)>0
    const referenceTokens=bankMatchTokens(line.reference||'')
    const descriptionTokens=bankMatchTokens(line.description)
    return bankReconciliationCandidates.filter(candidate=>{
      const selectedOnAnotherLine=Object.entries(bankCandidateSelection).some(([statementLineId,journalLineId])=>statementLineId!==line.id&&journalLineId===candidate.journal_line_id)
      if(candidate.is_matched||selectedOnAnotherLine)return false
      const expectedBookAmount=moneyIn?Number(candidate.debit):Number(candidate.credit)
      const oppositeBookAmount=moneyIn?Number(candidate.credit):Number(candidate.debit)
      return Number.isFinite(expectedBookAmount)&&expectedBookAmount===bankAmount&&oppositeBookAmount===0
    }).map(candidate=>{
      const reasons:string[]=[]
      const dayGap=bankDateDistance(line.transaction_date,candidate.entry_date)
      const datePoints=dayGap===0?25:dayGap===1?20:dayGap<=3?12:dayGap<=7?5:0
      if(dayGap===0)reasons.push('Tanggal sama')
      else if(dayGap<=7)reasons.push('Selisih tanggal '+dayGap+' hari')
      const searchableTokens=new Set(bankMatchTokens(candidate.entry_no+' '+candidate.description))
      const exactReference=referenceTokens.length>0&&referenceTokens.every(token=>searchableTokens.has(token))
      const refOverlap=referenceTokens.length?referenceTokens.filter(token=>searchableTokens.has(token)).length/referenceTokens.length:0
      const refPoints=exactReference?35:Math.round(refOverlap*20)
      if(exactReference)reasons.push('Referensi cocok')
      else if(refOverlap>0)reasons.push('Referensi mirip')
      const journalTokens=new Set(bankMatchTokens(candidate.description))
      const descriptionOverlap=descriptionTokens.length&&journalTokens.size
        ? descriptionTokens.filter(token=>journalTokens.has(token)).length/Math.max(descriptionTokens.length,journalTokens.size):0
      const descriptionPoints=Math.round(descriptionOverlap*20)
      if(descriptionOverlap>=0.75)reasons.push('Keterangan sangat mirip')
      else if(descriptionOverlap>=0.35)reasons.push('Keterangan mirip')
      reasons.push('Nominal dan arah cocok')
      return {candidate,score:Math.min(100,50+datePoints+refPoints+descriptionPoints),reasons}
    }).sort((a,b)=>b.score-a.score||a.candidate.entry_date.localeCompare(b.candidate.entry_date)||a.candidate.entry_no.localeCompare(b.candidate.entry_no))
  }

  const [bankReopenReason, setBankReopenReason] = useState('')
  const [payrollAccountingSetting, setPayrollAccountingSetting] = useState<PayrollAccountingSetting|null>(null)
  const [payrollAccountingMappings, setPayrollAccountingMappings] = useState<PayrollAccountingMapping[]>([])
  const [payrollAccountingForm, setPayrollAccountingForm] = useState({item_type:'earning' as 'earning'|'deduction',item_code:'',account_id:''})
  const [payrollAccountingSaving, setPayrollAccountingSaving] = useState(false)
  const [paymentAccountMappings, setPaymentAccountMappings] = useState<PaymentAccountMapping[]>([])
  const [expenseAccountMappings, setExpenseAccountMappings] = useState<ExpenseAccountMapping[]>([])
  const [paymentMappingForm, setPaymentMappingForm] = useState({payment_method:'cash' as PaymentAccountMapping['payment_method'],account_id:''})
  const [expenseMappingForm, setExpenseMappingForm] = useState({category_key:'',account_id:''})
  const [accountMappingSaving, setAccountMappingSaving] = useState(false)
  const [hrEmployees, setHrEmployees] = useState<HrEmployee[]>([])
  const [hrForm, setHrForm] = useState({ employee_code: '', full_name: '', email: '', phone: '', department: '', position: '', hire_date: '' })
  const [hrSaving, setHrSaving] = useState(false)
  const [hrAttendance, setHrAttendance] = useState<HrAttendance[]>([])
  const [hrLeaves, setHrLeaves] = useState<HrLeave[]>([])
  const [hrOvertime, setHrOvertime] = useState<HrOvertime[]>([])
  const [hrPayrollPeriods, setHrPayrollPeriods] = useState<HrPayrollPeriod[]>([])
  const [hrPayrollEntries, setHrPayrollEntries] = useState<HrPayrollEntry[]>([])
  const [hrPayrollItems, setHrPayrollItems] = useState<HrPayrollItem[]>([])
  const [hrPayrollAuditEvents, setHrPayrollAuditEvents] = useState<HrPayrollAuditEvent[]>([])
  const [selectedPayrollEntryId, setSelectedPayrollEntryId] = useState('')
  const [payrollItemDrafts, setPayrollItemDrafts] = useState<HrPayrollItemDraft[]>([])
  const [payrollItemForm, setPayrollItemForm] = useState<HrPayrollItemDraft>({item_type:'earning',item_code:'BASE',item_label:'Gaji pokok',amount:'',source:'manual',notes:''})
  const [payrollEmployees, setPayrollEmployees] = useState<PayrollEmployee[]>([])
  const [compensationHistory, setCompensationHistory] = useState<HrEmployeeCompensation[]>([])
  const [hrPayrollPeriodForm, setHrPayrollPeriodForm] = useState({ period_code: monthStartValue().slice(0,7), period_start: monthStartValue(), period_end: localDateValue(new Date()), notes: '' })
  const [hrPayrollEntryForm, setHrPayrollEntryForm] = useState({ period_id: '', employee_id: '', gross_amount: '', deduction_amount: '0' })
  const [hrPayrollSaving, setHrPayrollSaving] = useState(false)
  const [compensationForm, setCompensationForm] = useState({ employee_id:'', base_salary:'0', effective_from:localDateValue(new Date()), notes:'' })
  const [hrAttendanceForm, setHrAttendanceForm] = useState({employee_id:'',attendance_date:localDateValue(new Date()),status:'present' as HrAttendance['status'],check_in:'09:00',check_out:'17:00',note:''})
  const [hrLeaveForm, setHrLeaveForm] = useState({employee_id:'',leave_type:'annual' as HrLeave['leave_type'],start_date:localDateValue(new Date()),end_date:localDateValue(new Date()),reason:''})
  const [hrOvertimeForm, setHrOvertimeForm] = useState({employee_id:'',overtime_date:localDateValue(new Date()),start_time:'17:00',end_time:'19:00',reason:''})
  const [hrOperationSaving, setHrOperationSaving] = useState(false)
  const [actorProfiles, setActorProfiles] = useState<Record<string, string>>({})
  const [openingCash, setOpeningCash] = useState('0')
  const [countedCash, setCountedCash] = useState('')
  const [closingNote, setClosingNote] = useState('')
  const [expenseForm, setExpenseForm] = useState({ category: 'Operasional', description: '', amount: '', payment_method: 'cash' })
  const [expenseSaving, setExpenseSaving] = useState(false)
  const [reportStart, setReportStart] = useState(monthStartValue)
  const [reportEnd, setReportEnd] = useState(() => localDateValue(new Date()))
  const [loadingData, setLoadingData] = useState(false)
  const [search, setSearch] = useState('')
  const [productCategory, setProductCategory] = useState('Semua')
  const [modal, setModal] = useState(false)
  const [editing, setEditing] = useState<Product | null>(null)
  const [saving, setSaving] = useState(false)
  const [formError, setFormError] = useState('')
  const [productImageFile, setProductImageFile] = useState<File | null>(null)
  const [productImagePreview, setProductImagePreview] = useState<string | null>(null)
  const [productForm, setProductForm] = useState({ name: '', sku: '', category: '', price: '', cost: '', stock: '0' })
  const [cart, setCart] = useState<Array<{ product: Product; quantity: number }>>([])
  const [discount, setDiscount] = useState('0')
  const [paymentMethod, setPaymentMethod] = useState<'cash' | 'qris' | 'transfer' | 'debit'>('cash')
  const [cashReceived, setCashReceived] = useState('')
  const [checkoutBusy, setCheckoutBusy] = useState(false)
  const [receipt, setReceipt] = useState<{ sale_id: string; invoice_no: string; subtotal: number; discount: number; total: number; payment_method: string; paid_amount: number; change_amount: number; item_count: number } | null>(null)
  const [inviteEmail, setInviteEmail] = useState('')
  const [inviteFullName, setInviteFullName] = useState('')
  const [inviteRole, setInviteRole] = useState<'admin'|'hrd'|'finance'|'cashier'|'warehouse'>('cashier')
  const [accountMode, setAccountMode] = useState<'invite'|'create'>('invite')
  const [initialPassword, setInitialPassword] = useState('')
  const [inviteBusy, setInviteBusy] = useState(false)
  const [editingMember, setEditingMember] = useState<Member | null>(null)
  const [memberName, setMemberName] = useState('')
  const [memberRole, setMemberRole] = useState<'admin'|'hrd'|'finance'|'cashier'|'warehouse'>('cashier')
  const [memberSaving, setMemberSaving] = useState(false)
  const [memberResetting, setMemberResetting] = useState<string | null>(null)
  const [recoveryMode, setRecoveryMode] = useState(false)
  const [newPassword, setNewPassword] = useState('')
  const [confirmNewPassword, setConfirmNewPassword] = useState('')

  useEffect(() => {
    if (!supabase) return
    supabase.auth.getSession().then(({ data }) => setSession(data.session))
    const { data } = supabase.auth.onAuthStateChange((event, next) => { if (event === 'PASSWORD_RECOVERY') setRecoveryMode(true); setSession(next) })
    return () => data.subscription.unsubscribe()
  }, [])

  async function saveWorkspaceName(event: React.FormEvent) {
    event.preventDefault()
    if (!supabase || !workspace || currentRole !== 'owner' || workspaceSaving) return
    const name = workspaceNameDraft.trim()
    if (name.length < 2 || name.length > 100) { setWorkspaceMessage('Nama toko harus terdiri dari 2–100 karakter.'); return }
    if (name === workspace.name) { setWorkspaceMessage('Tidak ada perubahan nama toko.'); return }
    setWorkspaceSaving(true); setWorkspaceMessage('')
    const { data, error } = await supabase.from('workspaces').update({ name }).eq('id', workspace.id).select('id,name,slug,logo_url,banner_url,tagline,business_type,address,phone,primary_color,accent_color').single()
    setWorkspaceSaving(false)
    if (error || !data) { setWorkspaceMessage(error?.message || 'Nama toko gagal disimpan. Periksa izin database.'); return }
    setWorkspace(data as Workspace); setWorkspaceNameDraft(data.name); setWorkspaceMessage('Nama toko berhasil diperbarui.')
  }

  const loadWorkspace = useCallback(async () => {
    if (!supabase || !session?.user) { setWorkspace(null); setWorkspaceOptions([]); setWorkspaceRoles({}); return }
    const { data, error } = await supabase.from('memberships').select('role,workspace:workspaces(id,name,slug,logo_url,banner_url,tagline,business_type,address,phone,primary_color,accent_color)').eq('user_id', session.user.id).order('created_at', { ascending: true })
    if (error) { setNotice(error.message); return }
    const options = (data || []).flatMap((row: any) => {
      const value = Array.isArray(row.workspace) ? row.workspace[0] : row.workspace
      return value ? [{ workspace: value as Workspace, role: String(row.role || 'member') }] : []
    })
    const unique = options.filter((item, index, all) => all.findIndex(other => other.workspace.id === item.workspace.id) === index)
    const nextOptions = unique.map(item => item.workspace)
    const roles = Object.fromEntries(unique.map(item => [item.workspace.id, item.role])) as Record<string, string>
    setWorkspaceOptions(nextOptions); setWorkspaceRoles(roles)
    if (!nextOptions.length) { setWorkspace(null); return }
    const savedId = window.localStorage.getItem('modudeck-active-workspace:' + session.user.id)
    const next = nextOptions.find(item => item.id === savedId) || nextOptions[0]
    setWorkspace(next); setWorkspaceNameDraft(next.name)
    setBrandingDraft({ logo_url: next.logo_url || '', banner_url: next.banner_url || '', tagline: next.tagline || '', business_type: next.business_type || 'general', address: next.address || '', phone: next.phone || '', primary_color: next.primary_color || '#166534', accent_color: next.accent_color || '#84cc16' })
  }, [session])
  function switchWorkspace(workspaceId: string) {
    const next = workspaceOptions.find(item => item.id === workspaceId)
    if (!next || !session?.user) return
    window.localStorage.setItem('modudeck-active-workspace:' + session.user.id, next.id)
    setWorkspace(next); setWorkspaceNameDraft(next.name); setWorkspaceMessage(''); setNotice('')
    setBrandingDraft({ logo_url: next.logo_url || '', banner_url: next.banner_url || '', tagline: next.tagline || '', business_type: next.business_type || 'general', address: next.address || '', phone: next.phone || '', primary_color: next.primary_color || '#166534', accent_color: next.accent_color || '#84cc16' })
    setPage('dashboard')
  }

  async function saveBranding(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || currentRole !== 'owner' || brandingSaving) return
    if ([brandingDraft.logo_url, brandingDraft.banner_url].filter(Boolean).some(value => !/^https:\/\//i.test(value))) { setWorkspaceMessage('Logo dan banner harus menggunakan tautan HTTPS yang valid.'); return }
    setBrandingSaving(true); setWorkspaceMessage('')
    const payload = { ...brandingDraft, logo_url: brandingDraft.logo_url.trim() || null, banner_url: brandingDraft.banner_url.trim() || null, tagline: brandingDraft.tagline.trim() || null, address: brandingDraft.address.trim() || null, phone: brandingDraft.phone.trim() || null }
    const { data, error } = await supabase.from('workspaces').update(payload).eq('id', workspace.id).select('id,name,slug,logo_url,banner_url,tagline,business_type,address,phone,primary_color,accent_color').single()
    setBrandingSaving(false)
    if (error || !data) { setWorkspaceMessage(error?.message || 'Identitas bisnis gagal disimpan.'); return }
    setWorkspace(data as Workspace); setWorkspaceMessage('Identitas dan tampilan bisnis berhasil disimpan.')
  }

  const loadData = useCallback(async () => {
    if (!supabase || !workspace) return
    setLoadingData(true)
    const endExclusive = new Date(reportEnd + 'T00:00:00')
    endExclusive.setDate(endExclusive.getDate() + 1)
    let salesQuery = supabase.from('sales').select('id,invoice_no,subtotal,discount,total,payment_method,paid_amount,change_amount,created_at,status,void_reason').eq('workspace_id', workspace.id).gte('created_at', new Date(reportStart + 'T00:00:00').toISOString()).lt('created_at', endExclusive.toISOString()).order('created_at', { ascending: false }).limit(5000)
    const [p, m, s, active, shiftRows, expenseRows, auditRows, accountsResult, journalResult, periodsResult, bankReconciliationsResult] = await Promise.all([
      supabase.from('products').select('*').eq('workspace_id', workspace.id).order('created_at', { ascending: false }),
      supabase.from('memberships').select('id,role,user_id,created_at').eq('workspace_id', workspace.id).order('created_at'),
      salesQuery,
      supabase.from('cash_shifts').select('id,opened_at,opening_cash,status,closed_at,counted_cash,expected_cash,cash_difference').eq('workspace_id', workspace.id).eq('status','open').maybeSingle(),
      supabase.from('cash_shifts').select('id,opened_at,opening_cash,status,closed_at,counted_cash,expected_cash,cash_difference').eq('workspace_id', workspace.id).order('opened_at',{ascending:false}).limit(50),
      supabase.from('expenses').select('id,category,description,amount,payment_method,expense_date,created_at,shift_id,status,void_reason').eq('workspace_id', workspace.id).gte('expense_date',reportStart).lte('expense_date',reportEnd).order('expense_date',{ascending:false}).limit(5000),
      supabase.from('activity_audit_log').select('id,table_name,record_id,action,actor_id,actor_name_snapshot,occurred_at,old_data,new_data').eq('workspace_id',workspace.id).order('occurred_at',{ascending:false}).limit(300),
      supabase.from('chart_of_accounts').select('id,code,name,account_type,normal_balance,is_system,is_active').eq('workspace_id',workspace.id).order('code'),
      supabase.from('journal_entries').select('id,entry_no,entry_date,description,source_type,status,created_at').eq('workspace_id',workspace.id).order('entry_date',{ascending:false}).limit(100),
      supabase.from('accounting_periods').select('id,period_code,period_start,period_end,status,notes,created_at,closed_at').eq('workspace_id',workspace.id).order('period_start',{ascending:false}).limit(100),
      supabase.from('accounting_bank_reconciliations').select('id,account_id,period_start,period_end,statement_opening_balance,statement_closing_balance,status,created_at,reconciled_at').eq('workspace_id',workspace.id).order('period_end',{ascending:false}).limit(100)
    ])
    if (p.error) setNotice(p.error.message)
    else setProducts((p.data || []) as Product[])
    if (!accountsResult.error) setAccounts((accountsResult.data || []) as Account[])
    else if (accountsResult.error.code !== '42P01' && accountsResult.error.code !== '42501') setNotice(accountsResult.error.message)
    if (!journalResult.error) setJournalEntries((journalResult.data || []) as JournalEntry[])
    else if (journalResult.error.code !== '42P01' && journalResult.error.code !== '42501') setNotice(journalResult.error.message)
    if (!periodsResult.error) setAccountingPeriods((periodsResult.data||[]) as AccountingPeriod[])
    else if (!['42P01','42501'].includes(periodsResult.error.code||'')) setNotice(periodsResult.error.message)
    if (!bankReconciliationsResult.error) {
      const rows=(bankReconciliationsResult.data||[]) as BankReconciliation[]
      setBankReconciliations(rows)
      setSelectedBankReconciliationId(current=>current&&rows.some(row=>row.id===current)?current:(rows.find(row=>row.status==='draft')?.id||rows[0]?.id||''))
    } else if (!['42P01','42501'].includes(bankReconciliationsResult.error.code||'')) setNotice(bankReconciliationsResult.error.message)
    const accountingReportResult = await supabase.rpc('get_workspace_accounting_balances', { p_workspace_id:workspace.id, p_date_from:reportStart, p_date_to:reportEnd })
    if (!accountingReportResult.error) {
      const balances = (accountingReportResult.data || []) as AccountingBalance[]
      setAccountingBalances(balances)
      setSelectedLedgerAccountId(current => current && balances.some(row=>row.account_id===current) ? current : (balances.find(row=>row.account_type==='asset')?.account_id || balances[0]?.account_id || ''))
    } else setNotice('Laporan akuntansi belum dapat dimuat: ' + accountingReportResult.error.message)
    const [payrollAccountingSettingResult,payrollAccountingMappingsResult,paymentMappingsResult,expenseMappingsResult] = await Promise.all([
      supabase.from('accounting_payroll_settings').select('workspace_id,payroll_payable_account_id').eq('workspace_id',workspace.id).maybeSingle(),
      supabase.from('accounting_payroll_mappings').select('id,item_type,item_code,account_id').eq('workspace_id',workspace.id).order('item_type').order('item_code'),
      supabase.from('accounting_payment_mappings').select('id,payment_method,account_id').eq('workspace_id',workspace.id).order('payment_method'),
      supabase.from('accounting_expense_mappings').select('id,category_key,account_id').eq('workspace_id',workspace.id).order('category_key')
    ])
    if (!payrollAccountingSettingResult.error) setPayrollAccountingSetting((payrollAccountingSettingResult.data||null) as PayrollAccountingSetting|null)
    else if (!['42P01','42501'].includes(payrollAccountingSettingResult.error.code||'')) setNotice(payrollAccountingSettingResult.error.message)
    if (!payrollAccountingMappingsResult.error) setPayrollAccountingMappings((payrollAccountingMappingsResult.data||[]) as PayrollAccountingMapping[])
    else if (!['42P01','42501'].includes(payrollAccountingMappingsResult.error.code||'')) setNotice(payrollAccountingMappingsResult.error.message)
    if (!paymentMappingsResult.error) setPaymentAccountMappings((paymentMappingsResult.data||[]) as PaymentAccountMapping[])
    else if (!['42P01','42501'].includes(paymentMappingsResult.error.code||'')) setNotice(paymentMappingsResult.error.message)
    if (!expenseMappingsResult.error) setExpenseAccountMappings((expenseMappingsResult.data||[]) as ExpenseAccountMapping[])
    else if (!['42P01','42501'].includes(expenseMappingsResult.error.code||'')) setNotice(expenseMappingsResult.error.message)
    const hrResult = await supabase.from('hr_employees').select('id,employee_code,full_name,email,phone,department,position,employment_status,hire_date,notes').eq('workspace_id',workspace.id).order('full_name')
    if (!hrResult.error) setHrEmployees((hrResult.data || []) as HrEmployee[])
    else if (hrResult.error.code === '42501' || hrResult.error.code === '42P01') setHrEmployees([])
    else setNotice(hrResult.error.message)
    const payrollDirectoryResult = await supabase.rpc('get_workspace_payroll_employees', { target_workspace: workspace.id })
    if (!payrollDirectoryResult.error) setPayrollEmployees((payrollDirectoryResult.data || []) as PayrollEmployee[])
    else if (payrollDirectoryResult.error.code === '42501' || payrollDirectoryResult.error.code === '42P01') setPayrollEmployees([])
    else setNotice(payrollDirectoryResult.error.message)
    const compensationResult = await supabase.from('hr_employee_compensation')
      .select('id,employee_id,base_salary,effective_from,effective_to,notes,created_at')
      .eq('workspace_id',workspace.id).order('effective_from',{ascending:false}).limit(500)
    if (!compensationResult.error) setCompensationHistory((compensationResult.data || []) as HrEmployeeCompensation[])
    else if (compensationResult.error.code === '42501' || compensationResult.error.code === '42P01') setCompensationHistory([])
    else setNotice(compensationResult.error.message)
    const [attendanceResult, leaveResult, overtimeResult] = await Promise.all([
      supabase.from('hr_attendance').select('id,employee_id,attendance_date,status,check_in_at,check_out_at,note').eq('workspace_id',workspace.id).order('attendance_date',{ascending:false}).limit(200),
      supabase.from('hr_leave_requests').select('id,employee_id,leave_type,start_date,end_date,reason,status,decision_note').eq('workspace_id',workspace.id).order('created_at',{ascending:false}).limit(200),
      supabase.from('hr_overtime').select('id,employee_id,overtime_date,start_at,end_at,minutes,reason,status,decision_note').eq('workspace_id',workspace.id).order('overtime_date',{ascending:false}).limit(200)
    ])
    if (!attendanceResult.error) setHrAttendance((attendanceResult.data||[]) as HrAttendance[]); else if (!['42P01','42501'].includes(attendanceResult.error.code||'')) setNotice(attendanceResult.error.message)
    if (!leaveResult.error) setHrLeaves((leaveResult.data||[]) as HrLeave[]); else if (!['42P01','42501'].includes(leaveResult.error.code||'')) setNotice(leaveResult.error.message)
    if (!overtimeResult.error) setHrOvertime((overtimeResult.data||[]) as HrOvertime[]); else if (!['42P01','42501'].includes(overtimeResult.error.code||'')) setNotice(overtimeResult.error.message)
    const [payrollPeriodsResult, payrollEntriesResult, payrollItemsResult, payrollAuditResult] = await Promise.all([
      supabase.from('hr_payroll_periods').select('id,period_code,period_start,period_end,status,notes,created_at,reviewed_entry_count,reviewed_net_amount,reviewed_by,approved_by,paid_by,paid_at,journal_entry_id').eq('workspace_id',workspace.id).order('period_start',{ascending:false}).limit(36),
      supabase.from('hr_payroll_entries').select('id,payroll_period_id,employee_id,employee_code_snapshot,employee_name_snapshot,base_salary_snapshot,gross_amount,deduction_amount,net_amount,calculation_status').eq('workspace_id',workspace.id).order('created_at',{ascending:false}).limit(1000),
      supabase.from('hr_payroll_items').select('id,payroll_entry_id,item_type,item_code,item_label,amount,source,notes').eq('workspace_id',workspace.id).order('created_at',{ascending:true}).limit(5000),
      supabase.from('hr_payroll_audit_log').select('id,payroll_period_id,event_type,from_status,to_status,actor_id,occurred_at,details').eq('workspace_id',workspace.id).order('occurred_at',{ascending:false}).limit(250)
    ])
    if (!payrollPeriodsResult.error) setHrPayrollPeriods((payrollPeriodsResult.data||[]) as HrPayrollPeriod[]); else if (!['42P01','42501'].includes(payrollPeriodsResult.error.code||'')) setNotice(payrollPeriodsResult.error.message)
    if (!payrollEntriesResult.error) setHrPayrollEntries((payrollEntriesResult.data||[]) as HrPayrollEntry[]); else if (!['42P01','42501'].includes(payrollEntriesResult.error.code||'')) setNotice(payrollEntriesResult.error.message)
    if (!payrollItemsResult.error) setHrPayrollItems((payrollItemsResult.data||[]) as HrPayrollItem[]); else if (!['42P01','42501'].includes(payrollItemsResult.error.code||'')) setNotice(payrollItemsResult.error.message)
    if (!payrollAuditResult.error) setHrPayrollAuditEvents((payrollAuditResult.data||[]) as HrPayrollAuditEvent[]); else if (!['42P01','42501'].includes(payrollAuditResult.error.code||'')) setNotice(payrollAuditResult.error.message)
    if (!m.error) {
      const workspaceMembers = (m.data || []) as Member[]
      setMembers(workspaceMembers)
      const signedInMember = workspaceMembers.find(member => member.user_id === session?.user.id)
      if (signedInMember?.role === 'owner') {
        const { data: contactData, error: contactError } = await supabase.functions.invoke('invite-workspace-member', { body: { action: 'list_members', workspace_id: workspace.id } })
        if (!contactError && contactData?.emails) setMemberEmails(contactData.emails as Record<string, string>)
        else {
          setMemberEmails({})
          if (contactError) {
            console.error('member_email_lookup_failed', contactError.message)
            setNotice('Email anggota gagal dimuat. Muat ulang halaman untuk mencoba kembali.')
          }
        }
      } else {
        setMemberEmails({})
      }
    }
    if (!active.error) setActiveShift((active.data || null) as Shift | null); else if (active.error.code !== '42P01') setNotice(active.error.message)
    if (!shiftRows.error) setShifts((shiftRows.data || []) as Shift[]); else if (shiftRows.error.code !== '42P01') setNotice(shiftRows.error.message)
    if (!expenseRows.error) setExpenses((expenseRows.data || []) as Expense[]); else if (expenseRows.error.code !== '42P01') setNotice(expenseRows.error.message)
    if (!auditRows.error) {
      const auditEntries = (auditRows.data || []) as ActivityAudit[]
      setActivityAudit(auditEntries)
      const actorIds = Array.from(new Set([...auditEntries.map(row => row.actor_id), ...((m.data || []) as Member[]).map(member => member.user_id), ...(((payrollAuditResult.data || []) as HrPayrollAuditEvent[]).map(event => event.actor_id))].filter((id): id is string => Boolean(id))))
      if (actorIds.length) {
        const profileRows = await supabase.from('profiles').select('id,full_name').in('id', actorIds)
        if (!profileRows.error) {
          const names = Object.fromEntries(((profileRows.data || []) as ActorProfile[]).map(profile => [profile.id, profile.full_name]))
          setActorProfiles(names)
        } else if (profileRows.error.code !== '42501') setNotice(profileRows.error.message)
      } else setActorProfiles({})
    } else if (auditRows.error.code !== '42P01' && auditRows.error.code !== '42501') setNotice(auditRows.error.message)
    if (!s.error) {
      const rows = (s.data || []) as Sale[]
      setSales(rows)
      if (rows.length) {
        const itemResult = await supabase.from('sale_items').select('sale_id,product_name,quantity,unit_price,unit_cost,line_total').in('sale_id', rows.map(row => row.id))
        if (itemResult.error) setNotice(itemResult.error.message)
        else setSaleItems((itemResult.data || []) as SaleItem[])
      } else setSaleItems([])
    } else if (s.error.code !== '42P01') setNotice(s.error.message)
    setLoadingData(false)
  }, [workspace, reportStart, reportEnd, session?.user.id])

  useEffect(() => { void loadWorkspace() }, [loadWorkspace])
  useEffect(() => { void loadData() }, [loadData])
  useEffect(() => {
    if (!supabase || !workspace || page !== 'accounting' || !selectedLedgerAccountId) { setGeneralLedgerLines([]); return }
    let cancelled = false
    setGeneralLedgerLoading(true)
    void supabase.rpc('get_workspace_general_ledger', { p_workspace_id:workspace.id, p_account_id:selectedLedgerAccountId, p_date_from:reportStart, p_date_to:reportEnd })
      .then(({data,error}) => {
        if (cancelled) return
        if (error) setNotice('Buku besar gagal dimuat: ' + error.message)
        else setGeneralLedgerLines((data || []) as GeneralLedgerLine[])
        setGeneralLedgerLoading(false)
      })
    return () => { cancelled = true }
  }, [workspace,page,selectedLedgerAccountId,reportStart,reportEnd])
  useEffect(() => {
    if (!supabase || !workspace || page !== 'accounting' || !selectedBankReconciliationId) {
      setBankStatementLines([]); setBankReconciliationCandidates([]); return
    }
    let cancelled=false
    void Promise.all([
      supabase.from('accounting_bank_statement_lines').select('id,transaction_date,description,reference,statement_debit,statement_credit,matched_journal_line_id').eq('workspace_id',workspace.id).eq('reconciliation_id',selectedBankReconciliationId).order('transaction_date'),
      supabase.rpc('get_workspace_bank_reconciliation_candidates',{p_workspace_id:workspace.id,p_reconciliation_id:selectedBankReconciliationId})
    ]).then(([lines,candidates])=>{
      if(cancelled)return
      if(lines.error)setNotice('Mutasi rekening koran gagal dimuat: '+lines.error.message)
      else setBankStatementLines((lines.data||[]) as BankStatementLine[])
      if(candidates.error)setNotice('Kandidat buku besar gagal dimuat: '+candidates.error.message)
      else setBankReconciliationCandidates((candidates.data||[]) as BankReconciliationCandidate[])
    })
    return ()=>{cancelled=true}
  },[workspace,page,selectedBankReconciliationId,bankReconciliations])

  async function createBankReconciliation(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || bankReconciliationSaving) return
    const opening=Number(bankReconciliationForm.opening_balance), closing=Number(bankReconciliationForm.closing_balance)
    if (!bankReconciliationForm.account_id || !Number.isFinite(opening) || !Number.isFinite(closing) || bankReconciliationForm.period_start>bankReconciliationForm.period_end) {
      setNotice('Lengkapi akun bank, tanggal, dan saldo awal/akhir yang valid.'); return
    }
    setBankReconciliationSaving(true); setNotice('')
    const {data,error}=await supabase.rpc('create_workspace_bank_reconciliation',{
      p_workspace_id:workspace.id,p_account_id:bankReconciliationForm.account_id,
      p_period_start:bankReconciliationForm.period_start,p_period_end:bankReconciliationForm.period_end,
      p_statement_opening_balance:opening,p_statement_closing_balance:closing
    })
    if(error)setNotice(error.message)
    else {
      setSelectedBankReconciliationId(data as string)
      setBankStatementForm({transaction_date:bankReconciliationForm.period_start,description:'',reference:'',debit:'0',credit:'0'})
      setNotice('Rekonsiliasi bank dibuat. Masukkan mutasi rekening koran untuk mulai mencocokkan.')
      await loadData()
    }
    setBankReconciliationSaving(false)
  }

  async function addBankStatementLine(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !selectedBankReconciliationId || bankLineSaving) return
    const debit=Number(bankStatementForm.debit||0), credit=Number(bankStatementForm.credit||0)
    if (!bankStatementForm.description.trim() || !Number.isFinite(debit) || !Number.isFinite(credit) || debit<0 || credit<0 || ((debit>0)===(credit>0))) {
      setNotice('Isi keterangan dan tepat satu nilai: debit atau kredit rekening koran.'); return
    }
    setBankLineSaving(true); setNotice('')
    const {error}=await supabase.rpc('add_workspace_bank_statement_line',{
      p_workspace_id:workspace.id,p_reconciliation_id:selectedBankReconciliationId,
      p_transaction_date:bankStatementForm.transaction_date,p_description:bankStatementForm.description,
      p_reference:bankStatementForm.reference||null,p_statement_debit:debit,p_statement_credit:credit
    })
    if(error)setNotice(error.message)
    else {
      setBankStatementForm(prev=>({...prev,description:'',reference:'',debit:'0',credit:'0'}))
      setNotice('Mutasi rekening koran ditambahkan.')
      await loadData()
    }
    setBankLineSaving(false)
  }

  async function readBankCsvFile(file:File) {
    setBankCsvFile(file);setBankCsvHeaders([]);setBankCsvRecords([])
    if(file.size>5*1024*1024){setNotice('Ukuran CSV maksimal 5 MB.');return}
    if(!file.name.toLowerCase().endsWith('.csv')){setNotice('Pilih file .csv.');return}
    const matrix=parseCsvMatrix(await file.text());if(matrix.length<2){setNotice('CSV harus memiliki header dan minimal satu baris data.');return}
    const headers=matrix[0].map((v,i)=>v||('Kolom '+(i+1))),norm=headers.map(v=>v.toLowerCase().replace(/[^a-z0-9]/g,''))
    const find=(aliases:string[])=>headers[norm.findIndex(v=>aliases.includes(v))]||''
    setBankCsvHeaders(headers);setBankCsvRecords(matrix.slice(1))
    setBankCsvMapping({date:find(['tanggal','date','transactiondate','valuedate']),description:find(['keterangan','deskripsi','description','remark','details']),reference:find(['referensi','reference','ref','transactionid']),debit:find(['debit','uangkeluar','withdrawal']),credit:find(['kredit','credit','uangmasuk','deposit'])})
    setNotice('CSV terbaca. Periksa pemetaan kolom dan pratinjau sebelum impor.')
  }
  async function importBankCsv() {
    if(!supabase||!workspace||!selectedBankReconciliation||!bankCsvFile||bankCsvSaving)return
    const validRows=bankCsvPreview.filter((row):row is BankCsvParsedRow=>row!==null)
    if(!validRows.length||validRows.length!==bankCsvRecords.length){setNotice('Ada baris tidak valid. Periksa tanggal, keterangan, debit dan kredit.');return}
    if(validRows.some(r=>r.transaction_date<selectedBankReconciliation.period_start||r.transaction_date>selectedBankReconciliation.period_end)){setNotice('Ada tanggal di luar rentang rekonsiliasi.');return}
    if(!window.confirm('Impor '+validRows.length+' mutasi ke rekonsiliasi ini?'))return
    setBankCsvSaving(true);setNotice('')
    try{
      const digest=await crypto.subtle.digest('SHA-256',await bankCsvFile.arrayBuffer())
      const key=Array.from(new Uint8Array(digest)).map(v=>v.toString(16).padStart(2,'0')).join('')
      const {data,error}=await supabase.rpc('import_workspace_bank_statement_csv',{p_workspace_id:workspace.id,p_reconciliation_id:selectedBankReconciliation.id,p_import_key:key,p_file_name:bankCsvFile.name,p_rows:validRows.map(r=>({row_number:r.row_number,transaction_date:r.transaction_date,description:r.description,reference:r.reference,debit:r.debit,credit:r.credit}))})
      if(error)setNotice(error.message);else{setBankCsvFile(null);setBankCsvHeaders([]);setBankCsvRecords([]);setNotice('Berhasil mengimpor '+Number((data as Array<{imported_count:number}>|null)?.[0]?.imported_count||bankCsvPreview.length)+' mutasi. Silakan cocokkan dengan jurnal.');await loadData()}
    }catch(e){setNotice(e instanceof Error?e.message:'Gagal mengimpor CSV.')}
    setBankCsvSaving(false)
  }

  async function matchBankStatementLine(line: BankStatementLine) {
    const selectedJournalLineId=bankCandidateSelection[line.id]
    if (!supabase || !workspace || !selectedJournalLineId) { setNotice('Pilih jurnal buku besar yang sesuai terlebih dahulu.'); return }
    const candidateStillAvailable=getBankMatchSuggestions(line).some(item=>item.candidate.journal_line_id===selectedJournalLineId)
    if(!candidateStillAvailable) {
      setBankCandidateSelection(prev=>{const next={...prev};delete next[line.id];return next})
      setNotice('Pilihan jurnal sudah tidak tersedia atau telah dipilih untuk mutasi lain. Silakan pilih kandidat terbaru.')
      return
    }
    setBankLineSaving(true)
    const {error}=await supabase.rpc('match_workspace_bank_statement_line',{
      p_workspace_id:workspace.id,p_statement_line_id:line.id,p_journal_line_id:selectedJournalLineId
    })
    if(error)setNotice(error.message)
    else {
      setBankCandidateSelection(prev=>{const next={...prev};delete next[line.id];return next})
      setBankSuggestionExpanded(prev=>{const next={...prev};delete next[line.id];return next})
      setNotice('Mutasi berhasil dicocokkan.')
      await loadData()
    }
    setBankLineSaving(false)
  }

  async function unmatchBankStatementLine(line: BankStatementLine) {
    if (!supabase || !workspace) return
    setBankLineSaving(true)
    const {error}=await supabase.rpc('unmatch_workspace_bank_statement_line',{p_workspace_id:workspace.id,p_statement_line_id:line.id})
    if(error)setNotice(error.message)
    else {
      setBankCandidateSelection(prev=>{const next={...prev};delete next[line.id];return next})
      setBankSuggestionExpanded(prev=>{const next={...prev};delete next[line.id];return next})
      setNotice('Pencocokan mutasi dibatalkan.')
      await loadData()
    }
    setBankLineSaving(false)
  }

  async function finalizeBankReconciliation(reconciliation: BankReconciliation) {
    if (!supabase || !workspace || !window.confirm('Selesaikan rekonsiliasi ini? Setelah final, mutasi bank yang cocok tidak dapat diubah kecuali rekonsiliasi dibuka kembali.')) return
    setBankReconciliationSaving(true)
    const {error}=await supabase.rpc('finalize_workspace_bank_reconciliation',{p_workspace_id:workspace.id,p_reconciliation_id:reconciliation.id})
    if(error)setNotice(error.message)
    else { setNotice('Rekonsiliasi bank berhasil diselesaikan dan dikunci.'); await loadData() }
    setBankReconciliationSaving(false)
  }

  async function reopenBankReconciliation(reconciliation: BankReconciliation) {
    if (!supabase || !workspace || bankReopenReason.trim().length<10) { setNotice('Alasan membuka kembali rekonsiliasi minimal 10 karakter.'); return }
    setBankReconciliationSaving(true)
    const {error}=await supabase.rpc('reopen_workspace_bank_reconciliation',{
      p_workspace_id:workspace.id,p_reconciliation_id:reconciliation.id,p_reason:bankReopenReason.trim()
    })
    if(error)setNotice(error.message)
    else { setBankReopenReason(''); setNotice('Rekonsiliasi dibuka kembali dengan jejak audit.'); await loadData() }
    setBankReconciliationSaving(false)
  }

  async function createAccountingPeriod(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || periodSaving) return
    if (accountingPeriodForm.period_start>accountingPeriodForm.period_end || !accountingPeriodForm.period_code.trim()) {
      setNotice('Kode dan rentang periode akuntansi tidak valid.'); return
    }
    setPeriodSaving(true); setNotice('')
    const {error}=await supabase.rpc('create_workspace_accounting_period',{
      p_workspace_id:workspace.id,p_period_code:accountingPeriodForm.period_code,
      p_period_start:accountingPeriodForm.period_start,p_period_end:accountingPeriodForm.period_end,
      p_notes:accountingPeriodForm.notes||null
    })
    if(error)setNotice(error.message)
    else { setNotice('Periode akuntansi berhasil dibuat.'); await loadData() }
    setPeriodSaving(false)
  }

  async function closeAccountingPeriod(period: AccountingPeriod) {
    if (!supabase || !workspace || !window.confirm('Tutup periode '+period.period_code+'? Pastikan rekonsiliasi bank, shift, dan jurnal telah selesai.')) return
    setPeriodSaving(true)
    const {error}=await supabase.rpc('close_workspace_accounting_period',{
      p_workspace_id:workspace.id,p_period_id:period.id,p_reason:periodActionReason||null
    })
    if(error)setNotice(error.message)
    else { setPeriodActionReason(''); setNotice('Periode '+period.period_code+' berhasil ditutup dan dikunci.'); await loadData() }
    setPeriodSaving(false)
  }

  async function reopenAccountingPeriod(period: AccountingPeriod) {
    if (!supabase || !workspace || periodActionReason.trim().length<10) { setNotice('Alasan membuka kembali periode minimal 10 karakter.'); return }
    setPeriodSaving(true)
    const {error}=await supabase.rpc('reopen_workspace_accounting_period',{
      p_workspace_id:workspace.id,p_period_id:period.id,p_reason:periodActionReason.trim()
    })
    if(error)setNotice(error.message)
    else { setPeriodActionReason(''); setNotice('Periode '+period.period_code+' dibuka kembali dengan jejak audit.'); await loadData() }
    setPeriodSaving(false)
  }

  async function openShift() {
    if (!supabase || !workspace || activeShift) return
    const amount = Number(openingCash || 0)
    if (!Number.isFinite(amount) || amount < 0) { setNotice('Modal awal tidak valid.'); return }
    setSaving(true); setNotice('')
    const { error } = await supabase.from('cash_shifts').insert({ workspace_id: workspace.id, opened_by: session?.user.id, opening_cash: amount })
    if (error) setNotice(error.message); else { setOpeningCash('0'); await loadData(); setNotice('Shift kasir berhasil dibuka.') }
    setSaving(false)
  }
  async function closeShift() {
    if (!supabase || !activeShift) return
    if (countedCash.trim() === '' || !Number.isFinite(Number(countedCash)) || Number(countedCash) < 0) { setNotice('Masukkan jumlah uang fisik saat tutup shift.'); return }
    setSaving(true); setNotice('')
    const { data, error } = await supabase.rpc('close_cash_shift', { p_shift_id: activeShift.id, p_counted_cash: Number(countedCash), p_note: closingNote })
    if (error) setNotice(error.message)
    else {
      const result = data as { expected_cash: number; counted_cash: number; cash_difference: number }
      setNotice('Shift ditutup. Kas seharusnya ' + money(result.expected_cash) + ', uang fisik ' + money(result.counted_cash) + ', selisih ' + money(result.cash_difference) + '.')
      setCountedCash(''); setClosingNote(''); await loadData()
    }
    setSaving(false)
  }
  async function addHrEmployee(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !session || !['owner','admin','hrd'].includes(currentRole) || hrSaving) return
    if (!hrForm.employee_code.trim() || !hrForm.full_name.trim()) { setNotice('Kode dan nama pegawai wajib diisi.'); return }
    setHrSaving(true); setNotice('')
    const { error } = await supabase.from('hr_employees').insert({ workspace_id:workspace.id, employee_code:hrForm.employee_code.trim(), full_name:hrForm.full_name.trim(), email:hrForm.email.trim()||null, phone:hrForm.phone.trim()||null, department:hrForm.department.trim()||null, position:hrForm.position.trim()||null, hire_date:hrForm.hire_date||null, created_by:session.user.id })
    if (error) setNotice(error.code==='23505'?'Kode pegawai sudah digunakan di workspace ini.':error.message)
    else { setHrForm({employee_code:'',full_name:'',email:'',phone:'',department:'',position:'',hire_date:''}); await loadData(); setNotice('Data pegawai berhasil ditambahkan.') }
    setHrSaving(false)
  }

  async function addHrAttendance(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !session || !['owner','admin','hrd'].includes(currentRole) || hrOperationSaving) return
    if (!hrAttendanceForm.employee_id || !hrAttendanceForm.attendance_date) { setNotice('Pilih pegawai dan tanggal absensi.'); return }
    const checkIn = hrAttendanceForm.check_in ? new Date(hrAttendanceForm.attendance_date+'T'+hrAttendanceForm.check_in+':00').toISOString() : null
    const checkOut = hrAttendanceForm.check_out ? new Date(hrAttendanceForm.attendance_date+'T'+hrAttendanceForm.check_out+':00').toISOString() : null
    if (checkIn && checkOut && new Date(checkOut) < new Date(checkIn)) { setNotice('Jam pulang tidak boleh lebih awal dari jam masuk.'); return }
    setHrOperationSaving(true); setNotice('')
    const {error}=await supabase.from('hr_attendance').upsert({workspace_id:workspace.id,employee_id:hrAttendanceForm.employee_id,attendance_date:hrAttendanceForm.attendance_date,status:hrAttendanceForm.status,check_in_at:checkIn,check_out_at:checkOut,note:hrAttendanceForm.note.trim()||null,recorded_by:session.user.id},{onConflict:'workspace_id,employee_id,attendance_date'})
    if(error) setNotice(error.message); else {await loadData();setNotice('Absensi berhasil disimpan.')}
    setHrOperationSaving(false)
  }
  async function addHrLeave(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !session || !['owner','admin','hrd'].includes(currentRole) || hrOperationSaving) return
    if (!hrLeaveForm.employee_id || !hrLeaveForm.reason.trim() || hrLeaveForm.end_date < hrLeaveForm.start_date) {setNotice('Lengkapi pegawai, alasan, dan rentang tanggal cuti yang benar.');return}
    setHrOperationSaving(true);setNotice('')
    const {error}=await supabase.from('hr_leave_requests').insert({workspace_id:workspace.id,employee_id:hrLeaveForm.employee_id,leave_type:hrLeaveForm.leave_type,start_date:hrLeaveForm.start_date,end_date:hrLeaveForm.end_date,reason:hrLeaveForm.reason.trim(),requested_by:session.user.id})
    if(error)setNotice(error.message);else{await loadData();setNotice('Pengajuan cuti/izin berhasil dicatat.')}
    setHrOperationSaving(false)
  }
  async function decideHrRequest(table:'hr_leave_requests'|'hr_overtime',id:string,status:'approved'|'rejected') {
    if(!supabase||!workspace||!session||!['owner','admin','hrd'].includes(currentRole)||hrOperationSaving)return
    const decisionNote=window.prompt(status==='approved'?'Catatan persetujuan (opsional):':'Alasan penolakan:')
    if(status==='rejected'&&!decisionNote?.trim())return
    setHrOperationSaving(true);setNotice('')
    const {error}=await supabase.from(table).update({status,decided_by:session.user.id,decided_at:new Date().toISOString(),decision_note:decisionNote?.trim()||null}).eq('workspace_id',workspace.id).eq('id',id).eq('status','pending')
    if(error)setNotice(error.message);else{await loadData();setNotice(status==='approved'?'Pengajuan disetujui.':'Pengajuan ditolak.')}
    setHrOperationSaving(false)
  }
  async function addHrOvertime(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if(!supabase||!workspace||!session||!['owner','admin','hrd'].includes(currentRole)||hrOperationSaving)return
    if(!hrOvertimeForm.employee_id||!hrOvertimeForm.reason.trim()||hrOvertimeForm.end_time<=hrOvertimeForm.start_time){setNotice('Lengkapi data lembur dan pastikan jam selesai setelah jam mulai.');return}
    const startAt=new Date(hrOvertimeForm.overtime_date+'T'+hrOvertimeForm.start_time+':00')
    const endAt=new Date(hrOvertimeForm.overtime_date+'T'+hrOvertimeForm.end_time+':00')
    const minutes=Math.round((endAt.getTime()-startAt.getTime())/60000)
    if(minutes<=0||minutes>1440){setNotice('Durasi lembur tidak valid.');return}
    setHrOperationSaving(true);setNotice('')
    const {error}=await supabase.from('hr_overtime').insert({workspace_id:workspace.id,employee_id:hrOvertimeForm.employee_id,overtime_date:hrOvertimeForm.overtime_date,start_at:startAt.toISOString(),end_at:endAt.toISOString(),minutes,reason:hrOvertimeForm.reason.trim(),requested_by:session.user.id})
    if(error)setNotice(error.message);else{await loadData();setNotice('Pengajuan lembur berhasil dicatat.')}
    setHrOperationSaving(false)
  }

  async function createHrPayrollPeriod(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !session || !['owner','admin','finance'].includes(currentRole) || hrPayrollSaving) return
    const code = hrPayrollPeriodForm.period_code.trim()
    if (!code || !hrPayrollPeriodForm.period_start || !hrPayrollPeriodForm.period_end || hrPayrollPeriodForm.period_end < hrPayrollPeriodForm.period_start) { setNotice('Kode dan rentang periode payroll harus valid.'); return }
    setHrPayrollSaving(true); setNotice('')
    const { data, error } = await supabase.from('hr_payroll_periods').insert({ workspace_id:workspace.id, period_code:code, period_start:hrPayrollPeriodForm.period_start, period_end:hrPayrollPeriodForm.period_end, notes:hrPayrollPeriodForm.notes.trim()||null, created_by:session.user.id }).select('id').single()
    if (error) setNotice(error.code==='23505'?'Kode periode payroll sudah digunakan.':error.message)
    else { await loadData(); if(data?.id) setHrPayrollEntryForm(prev=>({...prev,period_id:data.id})); setNotice('Periode payroll draft berhasil dibuat.') }
    setHrPayrollSaving(false)
  }
  async function saveEmployeeCompensation(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !['owner','admin','finance'].includes(currentRole) || hrPayrollSaving) return
    const salary = Number(compensationForm.base_salary)
    if (!compensationForm.employee_id || !Number.isFinite(salary) || salary < 0 || !compensationForm.effective_from) {
      setNotice('Pilih pegawai, masukkan gaji pokok yang valid, dan tentukan tanggal berlaku.')
      return
    }
    setHrPayrollSaving(true); setNotice('')
    const { error } = await supabase.rpc('set_workspace_employee_compensation', {
      target_workspace: workspace.id,
      target_employee: compensationForm.employee_id,
      p_base_salary: salary,
      p_effective_from: compensationForm.effective_from,
      p_notes: compensationForm.notes.trim() || null,
    })
    if (error) setNotice(error.message)
    else {
      setCompensationForm({ employee_id:'', base_salary:'0', effective_from:localDateValue(new Date()), notes:'' })
      await loadData()
      setNotice('Riwayat kompensasi berhasil disimpan.')
    }
    setHrPayrollSaving(false)
  }

  async function addHrPayrollEntry(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !['owner','admin','finance'].includes(currentRole) || hrPayrollSaving) return
    const periodId = draftPayrollPeriods.some(period => period.id === hrPayrollEntryForm.period_id) ? hrPayrollEntryForm.period_id : draftPayrollPeriods[0]?.id || ''
    const employee = payrollEmployees.find(item=>item.employee_id===hrPayrollEntryForm.employee_id)
    const gross = Number(hrPayrollEntryForm.gross_amount)
    const deduction = Number(hrPayrollEntryForm.deduction_amount)
    if (!periodId || !employee || !Number.isFinite(gross) || !Number.isFinite(deduction) || gross < 0 || deduction < 0 || deduction > gross) { setNotice('Pilih periode dan pegawai, lalu pastikan nominal bruto dan potongan valid.'); return }
    setHrPayrollSaving(true); setNotice('')
    const { error } = await supabase.from('hr_payroll_entries').insert({ workspace_id:workspace.id, payroll_period_id:periodId, employee_id:employee.employee_id, employee_code_snapshot:employee.employee_code, employee_name_snapshot:employee.full_name, base_salary_snapshot:Number(employee.base_salary)||0, gross_amount:gross, deduction_amount:deduction, net_amount:gross-deduction, calculation_status:'manual_draft' })
    if (error) setNotice(error.code==='23505'?'Pegawai ini sudah memiliki entri pada periode payroll tersebut.':error.message)
    else { setHrPayrollEntryForm(prev=>({...prev,employee_id:'',gross_amount:'',deduction_amount:'0'})); await loadData(); setNotice('Entri payroll draft berhasil disimpan.') }
    setHrPayrollSaving(false)
  }

  function openPayrollComponents(entry: HrPayrollEntry) {
    setSelectedPayrollEntryId(entry.id)
    const existing=hrPayrollItems.filter(item=>item.payroll_entry_id===entry.id).map(item=>({
      item_type:item.item_type,item_code:item.item_code,item_label:item.item_label,
      amount:String(item.amount),source:item.source,notes:item.notes||''
    }))
    setPayrollItemDrafts(existing.length?existing:(Number(entry.base_salary_snapshot)>0?[{
      item_type:'earning',item_code:'BASE',item_label:'Gaji pokok',
      amount:String(Math.min(Number(entry.base_salary_snapshot),Number(entry.gross_amount))),
      source:'manual',notes:''
    }]:[]))
    setPayrollItemForm({item_type:'earning',item_code:'',item_label:'',amount:'',source:'manual',notes:''})
  }

  function addPayrollComponent(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const amount=Number(payrollItemForm.amount)
    if(!payrollItemForm.item_code.trim()||!payrollItemForm.item_label.trim()||!Number.isFinite(amount)||amount<=0){
      setNotice('Lengkapi kode, nama komponen, dan nominal lebih dari nol.');return
    }
    setPayrollItemDrafts(prev=>[...prev,{...payrollItemForm,amount:String(amount)}])
    setPayrollItemForm(prev=>({...prev,item_code:'',item_label:'',amount:'',notes:''}))
  }

  async function savePayrollComponents(entry: HrPayrollEntry) {
    if(!supabase||!workspace||hrPayrollSaving)return
    const items=payrollItemDrafts.map(item=>({...item,amount:Number(item.amount)}))
    const earning=items.filter(item=>item.item_type==='earning').reduce((sum,item)=>sum+item.amount,0)
    const deduction=items.filter(item=>item.item_type==='deduction').reduce((sum,item)=>sum+item.amount,0)
    if(Math.round(earning*100)!==Math.round(Number(entry.gross_amount)*100)||Math.round(deduction*100)!==Math.round(Number(entry.deduction_amount)*100)){
      setNotice('Rincian belum cocok. Total penghasilan harus '+money(Number(entry.gross_amount))+' dan total potongan harus '+money(Number(entry.deduction_amount))+'.');return
    }
    setHrPayrollSaving(true);setNotice('')
    const {error}=await supabase.rpc('set_workspace_payroll_entry_items',{
      target_workspace:workspace.id,target_entry:entry.id,p_items:items
    })
    if(error)setNotice(error.message)
    else{await loadData();setSelectedPayrollEntryId('');setPayrollItemDrafts([]);setNotice('Rincian komponen payroll berhasil disimpan dan cocok dengan total entri.')}
    setHrPayrollSaving(false)
  }

  function printPayrollPayslip(entry: HrPayrollEntry, period: HrPayrollPeriod) {
    if(period.status!=='paid'){setNotice('Slip gaji hanya tersedia setelah periode ditandai dibayar.');return}
    const items=hrPayrollItems.filter(item=>item.payroll_entry_id===entry.id)
    const earning=items.filter(item=>item.item_type==='earning')
    const deductions=items.filter(item=>item.item_type==='deduction')
    const escapeHtml=(value:unknown)=>String(value??'').replace(/[&<>"']/g,char=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[char]||char))
    const date=(value:string)=>new Date(value+'T00:00:00').toLocaleDateString('id-ID',{day:'2-digit',month:'long',year:'numeric'})
    const line=(item:HrPayrollItem)=>'<tr><td>'+escapeHtml(item.item_label)+'</td><td class="amount">'+money(Number(item.amount))+'</td></tr>'
    const html='<!doctype html><html lang="id"><head><meta charset="utf-8"><title>Slip Gaji '+escapeHtml(entry.employee_code_snapshot)+'</title><style>@page{size:A4;margin:16mm}*{box-sizing:border-box}body{font:13px Arial,sans-serif;color:#17202a}h1{font-size:22px;margin:0 0 5px}.muted{color:#667085}.header{border-bottom:2px solid #17202a;padding-bottom:14px;margin-bottom:20px}.meta{display:grid;grid-template-columns:1fr 1fr;gap:8px 24px;margin:18px 0 24px}.meta div{padding:7px 0;border-bottom:1px solid #e5e7eb}.meta b{display:block;margin-bottom:4px}.cols{display:grid;grid-template-columns:1fr 1fr;gap:18px}h2{font-size:14px;margin:0 0 8px}table{width:100%;border-collapse:collapse}td,th{padding:8px;border-bottom:1px solid #e5e7eb;text-align:left}.amount{text-align:right;white-space:nowrap}.total{margin-top:20px;margin-left:auto;width:48%;border:1px solid #d0d5dd;padding:14px}.total div{display:flex;justify-content:space-between;padding:5px 0}.net{font-size:18px;font-weight:bold;border-top:2px solid #17202a;margin-top:8px;padding-top:10px!important}.sign{display:grid;grid-template-columns:1fr 1fr;gap:80px;margin-top:55px;text-align:center}.sign div{border-top:1px solid #98a2b3;padding-top:8px}.foot{margin-top:28px;font-size:10px;color:#667085}@media print{body{-webkit-print-color-adjust:exact;print-color-adjust:exact}}</style></head><body><div class="header"><h1>'+escapeHtml(workspace?.name||'MODUDECK POS')+'</h1><div class="muted">SLIP GAJI / PAYSLIP</div></div><div class="meta"><div><b>Nama Pegawai</b>'+escapeHtml(entry.employee_name_snapshot)+'</div><div><b>Kode Pegawai</b>'+escapeHtml(entry.employee_code_snapshot)+'</div><div><b>Periode</b>'+escapeHtml(period.period_code)+'</div><div><b>Rentang Periode</b>'+date(period.period_start)+' — '+date(period.period_end)+'</div><div><b>Status Pembayaran</b>Sudah dibayar</div><div><b>Tanggal Pembayaran</b>'+escapeHtml(period.paid_at?new Date(period.paid_at).toLocaleDateString('id-ID',{day:'2-digit',month:'long',year:'numeric'}):'—')+'</div></div><div class="cols"><section><h2>PENGHASILAN</h2><table><tbody>'+(earning.length?earning.map(line).join(''):'<tr><td colspan="2">Tidak ada rincian</td></tr>')+'</tbody></table></section><section><h2>POTONGAN</h2><table><tbody>'+(deductions.length?deductions.map(line).join(''):'<tr><td colspan="2">Tidak ada potongan</td></tr>')+'</tbody></table></section></div><div class="total"><div><span>Total Penghasilan</span><b>'+money(Number(entry.gross_amount))+'</b></div><div><span>Total Potongan</span><b>'+money(Number(entry.deduction_amount))+'</b></div><div class="net"><span>Gaji Bersih</span><span>'+money(Number(entry.net_amount))+'</span></div></div><div class="sign"><div>Pegawai</div><div>Bagian Keuangan / Perusahaan</div></div><div class="foot">Dokumen ini dibuat secara elektronik oleh MODUDECK POS. Simpan sebagai dokumen pribadi. Dicetak: '+new Date().toLocaleString('id-ID')+'</div></body></html>'
    const printWindow=window.open('','_blank','width=900,height=700')
    if(!printWindow){setNotice('Popup diblokir browser. Izinkan popup untuk mengunduh slip gaji.');return}
    printWindow.document.open();printWindow.document.write(html);printWindow.document.close()
    window.setTimeout(()=>{if(!printWindow.closed){printWindow.focus();printWindow.print()}},350)
  }

  function exportPayrollCsv(period: HrPayrollPeriod) {
    const entries = hrPayrollEntries.filter(entry => entry.payroll_period_id === period.id)
    if (!entries.length) { setNotice('Belum ada entri payroll untuk diekspor.'); return }
    const rows = [
      ['Kode Periode','Tanggal Mulai','Tanggal Selesai','Kode Pegawai','Nama Pegawai','Gaji Pokok Snapshot','Bruto','Potongan','Bersih','Status Periode'],
      ...entries.map(entry => [
        period.period_code, period.period_start, period.period_end, entry.employee_code_snapshot,
        entry.employee_name_snapshot, entry.base_salary_snapshot, entry.gross_amount,
        entry.deduction_amount, entry.net_amount, period.status
      ])
    ]
    const csv = rows.map(row => row.map(value => '"' + String(value ?? '').replace(/"/g,'""') + '"').join(',')).join('\r\n')
    const blob = new Blob(['\ufeff' + csv], { type:'text/csv;charset=utf-8;' })
    const url = URL.createObjectURL(blob)
    const anchor = document.createElement('a')
    anchor.href = url
    anchor.download = 'payroll-' + period.period_code.replace(/[^a-zA-Z0-9_-]/g,'-') + '.csv'
    anchor.click()
    URL.revokeObjectURL(url)
    setNotice('Laporan payroll ' + period.period_code + ' berhasil diekspor.')
  }

  async function transitionHrPayrollPeriod(period: HrPayrollPeriod, action: 'submit'|'approve'|'paid'|'void') {
    if (!supabase || !workspace || !['owner','admin','finance'].includes(currentRole) || hrPayrollSaving) return
    let reason: string | null = null
    if (action === 'void') {
      reason = window.prompt('Masukkan alasan pembatalan payroll (minimal 8 karakter):')
      if (reason === null) return
      if (reason.trim().length < 8) { setNotice('Alasan pembatalan minimal 8 karakter.'); return }
      if (!window.confirm('Batalkan periode payroll ' + period.period_code + '? Data yang sudah dikirim untuk ditinjau tidak dapat diedit kembali.')) return
    }
    const rpcName = action === 'submit' ? 'submit_workspace_payroll_period'
      : action === 'approve' ? 'approve_workspace_payroll_period'
      : action === 'paid' ? 'mark_workspace_payroll_period_paid'
      : 'void_workspace_payroll_period'
    const args: Record<string, unknown> = { target_workspace: workspace.id, target_period: period.id }
    if (action === 'void') args.p_reason = reason?.trim()
    setHrPayrollSaving(true); setNotice('')
    const { error } = await supabase.rpc(rpcName, args)
    if (error) setNotice(error.message)
    else {
      await loadData()
      setNotice(action === 'submit' ? 'Payroll dikirim untuk ditinjau dan rincian dikunci.'
        : action === 'approve' ? 'Payroll berhasil disetujui.'
        : action === 'paid' ? 'Payroll berhasil ditandai dibayar dan jurnal akuntansi dibuat.'
        : 'Periode payroll berhasil dibatalkan.')
    }
    setHrPayrollSaving(false)
  }

  async function savePaymentAccountMapping(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if(!supabase||!workspace||!['owner','admin'].includes(currentRole)||accountMappingSaving)return
    if(!paymentMappingForm.account_id){setNotice('Pilih akun aset untuk metode pembayaran.');return}
    setAccountMappingSaving(true);setNotice('')
    const {error}=await supabase.from('accounting_payment_mappings').upsert({
      workspace_id:workspace.id,payment_method:paymentMappingForm.payment_method,account_id:paymentMappingForm.account_id
    },{onConflict:'workspace_id,payment_method'})
    if(error)setNotice(error.message)
    else{await loadData();setNotice('Pemetaan metode pembayaran berhasil disimpan.')}
    setAccountMappingSaving(false)
  }

  async function saveExpenseAccountMapping(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if(!supabase||!workspace||!['owner','admin'].includes(currentRole)||accountMappingSaving)return
    const categoryKey=expenseMappingForm.category_key.trim().toLocaleLowerCase('id-ID')
    if(!categoryKey||categoryKey.length>120||!expenseMappingForm.account_id){setNotice('Isi kategori maksimal 120 karakter dan pilih akun beban.');return}
    setAccountMappingSaving(true);setNotice('')
    const {error}=await supabase.from('accounting_expense_mappings').upsert({
      workspace_id:workspace.id,category_key:categoryKey,account_id:expenseMappingForm.account_id
    },{onConflict:'workspace_id,category_key'})
    if(error)setNotice(error.message)
    else{setExpenseMappingForm(prev=>({...prev,category_key:''}));await loadData();setNotice('Pemetaan kategori pengeluaran berhasil disimpan.')}
    setAccountMappingSaving(false)
  }

  async function updatePaymentAccountMapping(mapping: PaymentAccountMapping) {
    if(!supabase||!workspace||!['owner','admin'].includes(currentRole)||accountMappingSaving)return
    setAccountMappingSaving(true);setNotice('')
    const {error}=await supabase.from('accounting_payment_mappings').update({account_id:mapping.account_id})
      .eq('workspace_id',workspace.id).eq('id',mapping.id)
    if(error)setNotice(error.message)
    else{await loadData();setNotice('Akun metode pembayaran berhasil diperbarui.')}
    setAccountMappingSaving(false)
  }

  async function deleteExpenseAccountMapping(mapping: ExpenseAccountMapping) {
    if(!supabase||!workspace||!['owner','admin'].includes(currentRole)||accountMappingSaving)return
    if(!window.confirm('Hapus pemetaan kategori '+mapping.category_key+'? Transaksi baru akan memakai akun beban operasional standar.'))return
    setAccountMappingSaving(true);setNotice('')
    const {error}=await supabase.from('accounting_expense_mappings').delete().eq('workspace_id',workspace.id).eq('id',mapping.id)
    if(error)setNotice(error.message)
    else{await loadData();setNotice('Pemetaan kategori berhasil dihapus.')}
    setAccountMappingSaving(false)
  }

  async function savePayrollPayableAccount(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if(!supabase||!workspace||!['owner','admin'].includes(currentRole)||!payrollAccountingSetting?.payroll_payable_account_id)return
    setPayrollAccountingSaving(true);setNotice('')
    const {error}=await supabase.from('accounting_payroll_settings').upsert({
      workspace_id:workspace.id,payroll_payable_account_id:payrollAccountingSetting.payroll_payable_account_id
    },{onConflict:'workspace_id'})
    if(error)setNotice(error.message)
    else{await loadData();setNotice('Akun utang gaji berhasil disimpan.')}
    setPayrollAccountingSaving(false)
  }

  async function savePayrollAccountingMapping(event?: FormEvent<HTMLFormElement>) {
    event?.preventDefault()
    if(!supabase||!workspace||!['owner','admin'].includes(currentRole)||payrollAccountingSaving)return
    const itemCode=payrollAccountingForm.item_code.trim().toUpperCase()
    if(!itemCode||!payrollAccountingForm.account_id){setNotice('Isi kode komponen dan pilih akun.');return}
    setPayrollAccountingSaving(true);setNotice('')
    const {error}=await supabase.from('accounting_payroll_mappings').upsert({
      workspace_id:workspace.id,item_type:payrollAccountingForm.item_type,
      item_code:itemCode,account_id:payrollAccountingForm.account_id
    },{onConflict:'workspace_id,item_type,item_code'})
    if(error)setNotice(error.message)
    else{setPayrollAccountingForm(prev=>({...prev,item_code:''}));await loadData();setNotice('Pemetaan komponen payroll berhasil disimpan.')}
    setPayrollAccountingSaving(false)
  }

  async function deletePayrollAccountingMapping(mapping: PayrollAccountingMapping) {
    if(!supabase||!workspace||!['owner','admin'].includes(currentRole)||payrollAccountingSaving)return
    if(!window.confirm('Hapus pemetaan '+mapping.item_type+' '+mapping.item_code+'? Payroll dengan kode ini tidak dapat dibayar sampai dipetakan kembali.'))return
    setPayrollAccountingSaving(true);setNotice('')
    const {error}=await supabase.from('accounting_payroll_mappings').delete().eq('workspace_id',workspace.id).eq('id',mapping.id)
    if(error)setNotice(error.message)
    else{await loadData();setNotice('Pemetaan berhasil dihapus.')}
    setPayrollAccountingSaving(false)
  }

  async function updatePayrollAccountingMapping(mapping: PayrollAccountingMapping) {
    if(!supabase||!workspace||!['owner','admin'].includes(currentRole)||payrollAccountingSaving)return
    setPayrollAccountingSaving(true);setNotice('')
    const {error}=await supabase.from('accounting_payroll_mappings').update({account_id:mapping.account_id})
      .eq('workspace_id',workspace.id).eq('id',mapping.id)
    if(error)setNotice(error.message)
    else{await loadData();setNotice('Akun komponen payroll berhasil diperbarui.')}
    setPayrollAccountingSaving(false)
  }

  async function addExpense(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !session) return
    const amount = Number(expenseForm.amount)
    if (expenseForm.category.trim().toLocaleLowerCase('id-ID') === 'gaji') {
      setNotice('Pembayaran gaji harus diproses melalui modul HRD/Payroll, bukan pengeluaran kasir.')
      return
    }
    if (expenseForm.payment_method === 'cash' && !activeShift) { setNotice('Buka shift kasir terlebih dahulu untuk mencatat pengeluaran tunai.'); setPage('shifts'); return }
    if (!expenseForm.description.trim() || !Number.isFinite(amount) || amount <= 0) { setNotice('Isi keterangan dan nominal pengeluaran yang valid.'); return }
    setExpenseSaving(true); setNotice('')
    const { error } = await supabase.from('expenses').insert({
      workspace_id: workspace.id, shift_id: activeShift?.id || null, created_by: session.user.id,
      category: expenseForm.category, description: expenseForm.description.trim(), amount,
      payment_method: expenseForm.payment_method, expense_date: localDateValue(new Date())
    })
    if (error) setNotice(error.message)
    else { setExpenseForm({ category:'Operasional',description:'',amount:'',payment_method:'cash' }); await loadData(); setNotice('Pengeluaran berhasil dicatat.') }
    setExpenseSaving(false)
  }
  async function voidSale(sale: Sale) {
    if (!supabase || sale.status !== 'completed') return
    const reason = window.prompt('Masukkan alasan pembatalan/koreksi transaksi ' + sale.invoice_no + ':')
    if (reason === null) return
    if (!reason.trim()) { setNotice('Alasan pembatalan wajib diisi.'); return }
    setSaving(true); setNotice('')

    const { error } = await supabase.rpc('void_pos_sale', {
      p_sale_id: sale.id,
      p_reason: reason.trim()
    })

    if (!error) {
      setNotice('Transaksi dibatalkan. Stok dikembalikan dan audit trail tersimpan.')
      await loadData()
      setSaving(false)
      return
    }

    if (error.message.includes('Shift transaksi sudah ditutup')) {
      const confirmed = window.confirm(
        'Transaksi ini berasal dari shift yang sudah ditutup. Lanjutkan melalui KOREKSI RESMI?\n\n' +
        'Shift yang sudah ditutup dan angka kas finalnya tidak akan diubah. Stok akan dikembalikan dan koreksi dicatat di audit trail.\n\n' +
        'Pastikan dana transaksi benar-benar sudah dikembalikan kepada pelanggan sebelum memilih OK.'
      )
      if (!confirmed) {
        setNotice('Koreksi dibatalkan. Tidak ada perubahan pada transaksi.')
        setSaving(false)
        return
      }

      const refundConfirmed = window.confirm(
        'KONFIRMASI PENGEMBALIAN DANA\n\n' +
        'Apakah dana transaksi ini benar-benar sudah dikembalikan kepada pelanggan melalui metode pembayaran yang sesuai?'
      )
      if (!refundConfirmed) {
        setNotice('Koreksi tidak dilanjutkan karena pengembalian dana belum dikonfirmasi.')
        setSaving(false)
        return
      }

      const { error: correctionError } = await supabase.rpc('correct_closed_shift_sale', {
        p_sale_id: sale.id,
        p_reason: reason.trim(),
        p_refund_confirmed: true
      })
      if (correctionError) setNotice(correctionError.message)
      else {
        setNotice('Koreksi resmi berhasil. Stok dikembalikan, audit trail tersimpan, dan saldo final shift lama tetap tidak berubah.')
        await loadData()
      }
    } else {
      setNotice(error.message)
    }
    setSaving(false)
  }
  async function voidExpense(expense: Expense) {
    if (!supabase || expense.status !== 'active' || expense.payment_method === 'cash') return
    const reason = window.prompt('Masukkan alasan koreksi pengeluaran:')
    if (reason === null) return
    if (!reason.trim()) { setNotice('Alasan koreksi wajib diisi.'); return }
    setExpenseSaving(true); setNotice('')
    const { error } = await supabase.rpc('void_non_cash_expense', { p_expense_id: expense.id, p_reason: reason.trim() })
    if (error) setNotice(error.message)
    else { setNotice('Pengeluaran dikoreksi. Riwayat tetap tersimpan.'); await loadData() }
    setExpenseSaving(false)
  }

  const currentRole = (workspace && workspaceRoles[workspace.id]) || members.find(member => member.user_id === session?.user.id)?.role || 'member'
  const draftPayrollPeriods = hrPayrollPeriods.filter(period => period.status === 'draft')
  const selectedBankReconciliation = bankReconciliations.find(item=>item.id===selectedBankReconciliationId) || null
  const canManageMembers = currentRole === 'owner' || currentRole === 'admin'
  const canManageProducts = currentRole === 'owner' || currentRole === 'admin'
  const visibleNav = nav.filter(item => canAccessPage(currentRole, item.id))

  useEffect(() => {
    if (!canAccessPage(currentRole, page)) {
      setPage(currentRole === 'warehouse' ? 'products' : currentRole === 'cashier' ? 'cashier' : currentRole === 'hrd' ? 'hr' : currentRole === 'finance' ? 'payroll' : 'dashboard')
      setModal(false)
      setEditing(null)
      setNotice('Menu tersebut tidak tersedia untuk role akun ini.')
    }
  }, [currentRole, page])

  async function inviteMember(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || !canManageMembers || inviteBusy) return
    if (accountMode === 'create' && currentRole !== 'owner') { setNotice('Hanya Owner yang dapat membuat akun langsung.'); return }
    if (accountMode === 'create' && initialPassword.length < 12) { setNotice('Password awal minimal 12 karakter.'); return }
    const normalizedEmail = inviteEmail.trim().toLowerCase()
    if (!normalizedEmail || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalizedEmail)) {
      setNotice('Masukkan alamat email yang valid.')
      return
    }
    if (currentRole === 'admin' && !['cashier','warehouse'].includes(inviteRole)) {
      setNotice('Admin hanya dapat mengundang Kasir atau Gudang.')
      return
    }
    setInviteBusy(true)
    setNotice('')
    const { data, error } = await supabase.functions.invoke('invite-workspace-member', {
      body: {
        action: accountMode,
        password: accountMode === 'create' ? initialPassword : undefined,
        workspace_id: workspace.id,
        email: normalizedEmail,
        full_name: inviteFullName.trim(),
        role: inviteRole,
      },
    })
    if (error) {
      let detail = error.message || 'Undangan gagal dikirim.'
      // FunctionsHttpError keeps the actual Edge Function response in error.context.
      // Surface its status and response body instead of the generic non-2xx message.
      const context = (error as { context?: Response }).context
      if (context && typeof context.clone === 'function') {
        try {
          const responseBody = await context.clone().text()
          detail = `HTTP ${context.status}: ${responseBody || detail}`
        } catch {
          detail = `HTTP ${context.status}: ${detail}`
        }
      }
      setNotice(detail)
    } else if (data?.error) {
      setNotice(data.error)
    } else {
      setNotice(data?.message || 'Undangan berhasil dikirim.')
      setInviteEmail('')
      setInviteFullName('')
      setInitialPassword('')
      await loadData()
    }
    setInviteBusy(false)
  }

  async function saveMember(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || !workspace || currentRole !== 'owner' || !editingMember || memberSaving) return
    if (!memberName.trim()) { setNotice('Nama anggota wajib diisi.'); return }
    setMemberSaving(true)
    setNotice('')
    const { data, error } = await supabase.functions.invoke('invite-workspace-member', {
      body: { action: 'update_member', workspace_id: workspace.id, user_id: editingMember.user_id, full_name: memberName.trim(), role: memberRole }
    })
    if (error) {
      let detail = error.message || 'Perubahan anggota gagal.'
      const context = (error as { context?: Response }).context
      if (context && typeof context.clone === 'function') {
        try { detail = `HTTP ${context.status}: ${await context.clone().text() || detail}` } catch { detail = `HTTP ${context.status}: ${detail}` }
      }
      setNotice(detail)
    } else if (data?.error) setNotice(data.error)
    else {
      setNotice(data?.message || 'Anggota berhasil diperbarui.')
      setEditingMember(null)
      await loadData()
    }
    setMemberSaving(false)
  }

  async function sendMemberPasswordReset(member: Member) {
    if (!supabase || !workspace || currentRole !== 'owner' || member.role === 'owner' || memberResetting) return
    const memberLabel = actorProfiles[member.user_id] || memberEmails[member.user_id] || 'anggota ini'
    if (!window.confirm(`Kirim tautan reset password ke email ${memberEmails[member.user_id] || 'anggota ini'}? Tautan akan dikirim melalui email dan Owner tidak akan melihat password anggota.`)) return
    setMemberResetting(member.user_id)
    setNotice('')
    const { data, error } = await supabase.functions.invoke('invite-workspace-member', {
      body: { action: 'reset_password', workspace_id: workspace.id, user_id: member.user_id }
    })
    if (error) {
      let detail = error.message || 'Tautan reset password gagal dikirim.'
      const context = (error as { context?: Response }).context
      if (context && typeof context.clone === 'function') {
        try { detail = `HTTP ${context.status}: ${await context.clone().text() || detail}` } catch { detail = `HTTP ${context.status}: ${detail}` }
      }
      setNotice(detail)
    } else if (data?.error) setNotice(data.error)
    else setNotice(data?.message || `Tautan reset password dikirim untuk ${memberLabel}.`)
    setMemberResetting(null)
  }

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase) return
    setBusy(true); setNotice('')
    try {
      if (mode === 'register') {
        const { data, error } = await supabase.auth.signUp({ email, password, options: { data: { full_name: fullName, store_name: storeName }, emailRedirectTo: window.location.origin } })
        if (error) throw error
        setNotice(data.session ? 'Akun berhasil dibuat.' : 'Pendaftaran diterima. Periksa email untuk konfirmasi, lalu masuk kembali.')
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
  async function completePasswordReset(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!supabase || busy) return
    if (newPassword.length < 12) { setNotice('Password baru minimal 12 karakter.'); return }
    if (newPassword !== confirmNewPassword) { setNotice('Konfirmasi password tidak sama.'); return }
    setBusy(true)
    setNotice('')
    const { error } = await supabase.auth.updateUser({ password: newPassword })
    if (error) setNotice(error.message)
    else {
      setNotice('Password berhasil diperbarui. Silakan masuk menggunakan password baru.')
      setRecoveryMode(false)
      setNewPassword('')
      setConfirmNewPassword('')
      await supabase.auth.signOut()
    }
    setBusy(false)
  }
  async function signOut() { if (!supabase) return; await supabase.auth.signOut(); setWorkspace(null); setProducts([]) }
  function openNewProduct() {
    if (!canManageProducts) { setNotice('Role Gudang hanya dapat melihat katalog produk.'); return }
    setEditing(null); setProductForm({ name: '', sku: '', category: '', price: '', cost: '', stock: '0' }); setProductImageFile(null); setProductImagePreview(null); setFormError(''); setModal(true)
  }
  function openEditProduct(product: Product) {
    if (!canManageProducts) { setNotice('Role Gudang tidak dapat mengubah produk.'); return }
    setEditing(product); setProductForm({ name: product.name, sku: product.sku || '', category: product.category || '', price: String(product.price), cost: String(product.cost), stock: String(product.stock) }); setProductImageFile(null); setProductImagePreview(product.image_url || null); setFormError(''); setModal(true)
  }
  async function saveProduct(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!canManageProducts) { setFormError('Role Gudang hanya dapat melihat katalog produk.'); return }
    if (!supabase || !workspace) return
    setSaving(true); setFormError('')
    const payload = { workspace_id: workspace.id, name: productForm.name.trim(), sku: productForm.sku.trim() || null, category: productForm.category.trim() || null, price: Number(productForm.price), cost: Number(productForm.cost || 0), stock: Number(productForm.stock || 0), is_active: true }
    if (!payload.name || payload.price < 0 || payload.cost < 0 || payload.stock < 0 || !Number.isFinite(payload.price)) { setFormError('Periksa nama, harga, modal, dan stok. Nilai tidak boleh negatif.'); setSaving(false); return }
    if (productImageFile && (!['image/jpeg','image/png','image/webp'].includes(productImageFile.type) || productImageFile.size > 5 * 1024 * 1024)) { setFormError('Gunakan JPG, PNG, atau WebP maksimal 5 MB.'); setSaving(false); return }
    let imageUrl = editing?.image_url || null
    let imagePath: string | null = null
    if (productImageFile) {
      const extension = productImageFile.type === 'image/png' ? 'png' : productImageFile.type === 'image/webp' ? 'webp' : 'jpg'
      const objectId = editing?.id || crypto.randomUUID()
      imagePath = `${workspace.id}/${objectId}.${extension}`
      const { error: uploadError } = await supabase.storage.from('product-images').upload(imagePath, productImageFile, { upsert: true, contentType: productImageFile.type })
      if (uploadError) { setFormError('Foto gagal diunggah: ' + uploadError.message); setSaving(false); return }
      imageUrl = supabase.storage.from('product-images').getPublicUrl(imagePath).data.publicUrl
    }
    const result = editing
      ? await supabase.from('products').update({ ...payload, image_url: imageUrl }).eq('id', editing.id).eq('workspace_id', workspace.id)
      : await supabase.from('products').insert({ ...payload, image_url: imageUrl })
    if (result.error) {
      if (imagePath) await supabase.storage.from('product-images').remove([imagePath])
      setFormError(result.error.message)
    } else { setModal(false); setProductImageFile(null); setProductImagePreview(null); await loadData() }
    setSaving(false)
  }
  async function deleteProduct(product: Product) {
    if (!canManageProducts) { setNotice('Role Gudang tidak dapat menghapus produk.'); return }
    if (!supabase || !workspace || !window.confirm('Hapus produk ' + product.name + '?')) return
    const { error } = await supabase.from('products').delete().eq('id', product.id).eq('workspace_id', workspace.id)
    if (error) setNotice(error.message); else await loadData()
  }

  const cartSubtotal = cart.reduce((sum, line) => sum + line.product.price * line.quantity, 0)
  const discountValue = Math.max(0, Number(discount) || 0)
  const cartTotal = Math.max(0, cartSubtotal - discountValue)
  const receivedValue = paymentMethod === 'cash' ? Math.max(0, Number(cashReceived) || 0) : cartTotal
  function addToCart(product: Product) {
    if (product.stock < 1) return
    setCart(current => {
      const found = current.find(line => line.product.id === product.id)
      if (found) return current.map(line => line.product.id === product.id ? { ...line, quantity: Math.min(line.quantity + 1, product.stock) } : line)
      return [...current, { product, quantity: 1 }]
    })
  }
  function changeCartQuantity(productId: string, next: number) {
    setCart(current => current.flatMap(line => {
      if (line.product.id !== productId) return [line]
      if (next <= 0) return []
      return [{ ...line, quantity: Math.min(next, line.product.stock) }]
    }))
  }
  async function completeCheckout() {
    if (!supabase || !workspace || cart.length === 0 || checkoutBusy) return
    if (!activeShift) { setNotice('Buka shift kasir terlebih dahulu sebelum menerima pembayaran.'); setPage('shifts'); return }
    if (discountValue > cartSubtotal) { setNotice('Diskon tidak boleh melebihi subtotal.'); return }
    if (paymentMethod === 'cash' && receivedValue < cartTotal) { setNotice('Uang pembayaran masih kurang.'); return }
    setCheckoutBusy(true); setNotice('')
    let { data, error } = await supabase.rpc('create_pos_sale', {
      p_workspace_id: workspace.id,
      p_items: cart.map(line => ({ product_id: line.product.id, quantity: line.quantity })),
      p_discount: discountValue,
      p_payment_method: paymentMethod,
      p_paid_amount: receivedValue,
      p_shift_id: activeShift?.id ?? null
    })
    if (error) setNotice(error.message)
    else {
      setReceipt(data as typeof receipt)
      setCart([]); setDiscount('0'); setCashReceived('')
      await loadData()
    }
    setCheckoutBusy(false)
  }
  const filteredProducts = useMemo(() => products.filter(p => p.is_active && [p.name, p.sku || '', p.category || ''].join(' ').toLowerCase().includes(search.toLowerCase())), [products, search])
  const productCategories = ['Semua', ...Array.from(new Set(products.map(p => p.category?.trim()).filter((value): value is string => Boolean(value))))]
  const catalogProducts = filteredProducts.filter(p => productCategory === 'Semua' || (p.category?.trim() || 'Umum') === productCategory)
  const outOfStockCount = products.filter(p => p.stock <= 0).length
  const lowStock = products.filter(p => p.stock <= 5)
  const inventoryValue = products.reduce((sum, p) => sum + p.cost * p.stock, 0)
  const retailValue = products.reduce((sum, p) => sum + p.price * p.stock, 0)
  const activeSales = sales.filter(sale => sale.status === 'completed')
  const activeSaleIds = new Set(activeSales.map(sale => sale.id))
  const activeSaleItems = saleItems.filter(item => activeSaleIds.has(item.sale_id))
  const activeExpenses = expenses.filter(expense => expense.status === 'active')
  const reportRevenue = activeSales.reduce((sum, sale) => sum + Number(sale.total), 0)
  const reportCost = activeSaleItems.reduce((sum, item) => sum + Number(item.unit_cost) * Number(item.quantity), 0)
  const reportProfit = reportRevenue - reportCost
  const reportExpenseTotal = activeExpenses.reduce((sum, expense) => sum + Number(expense.amount), 0)
  const reportNetProfit = reportProfit - reportExpenseTotal
  const reportMargin = reportRevenue > 0 ? reportProfit / reportRevenue * 100 : 0
  const bestSellers = Object.values(saleItems.reduce<Record<string, { name: string; quantity: number; revenue: number }>>((acc, item) => {
    if (!activeSaleIds.has(item.sale_id)) return acc
    const key = item.product_name
    if (!acc[key]) acc[key] = { name: key, quantity: 0, revenue: 0 }
    acc[key].quantity += Number(item.quantity)
    acc[key].revenue += Number(item.line_total)
    return acc
  }, {})).sort((a, b) => b.quantity - a.quantity).slice(0, 5)
  const dashboardDailySales = Array.from({ length: 7 }, (_, index) => {
    const day = new Date(); day.setHours(0,0,0,0); day.setDate(day.getDate() - (6 - index))
    const key = localDateValue(day)
    const total = activeSales.filter(sale => localDateValue(new Date(sale.created_at)) === key).reduce((sum, sale) => sum + Number(sale.total), 0)
    return { key, label: day.toLocaleDateString('id-ID', { weekday: 'short' }), total }
  })
  const dashboardMaxSales = Math.max(1, ...dashboardDailySales.map(day => day.total))
  function exportReportCsv() {
    const rows = [['Jenis','Nomor struk','Tanggal','Kategori / Pembayaran','Keterangan','Subtotal','Diskon','Total / Nominal','Modal barang','Laba kotor'],
      ...activeSales.map(sale => {
        const cost = activeSaleItems.filter(item => item.sale_id === sale.id).reduce((sum, item) => sum + Number(item.unit_cost) * Number(item.quantity), 0)
        return ['Penjualan',sale.invoice_no,new Date(sale.created_at).toLocaleString('id-ID'),sale.payment_method,'',sale.subtotal,sale.discount,sale.total,cost,Number(sale.total)-cost]
      }),
      ...activeExpenses.map(expense => ['Pengeluaran','',expense.expense_date,expense.category,expense.description,'','',expense.amount,'',''])]
    const csv = rows.map(row => row.map(value => '"' + String(value ?? '').replace(/"/g, '""') + '"').join(',')).join('\r\n')
    const blob = new Blob(['\ufeff' + csv], { type: 'text/csv;charset=utf-8;' })
    const url = URL.createObjectURL(blob)
    const anchor = document.createElement('a')
    anchor.href = url; anchor.download = 'modudeck-laporan-' + reportStart + '-sd-' + reportEnd + '.csv'
    anchor.click(); URL.revokeObjectURL(url)
  }

  if (recoveryMode) return <main className="shell"><header className="top"><a className="brand" href="/"><img className="brand-logo" src={workspace?.logo_url || "/lontar-sewu-logo.png"} alt="Logo Edu Wisata Lontar Sewu"/>MODUDECK <i>POS</i></a><span className="tag"><b/> PEMULIHAN AKUN</span></header><section className="hero"><div className="intro"><div className="eyebrow"><LockKeyhole size={14}/> PEMULIHAN AKUN AMAN</div><h1>Buat password<br/><em>baru.</em></h1><p>Atur ulang password akun MODUDECK POS kamu. Gunakan password yang kuat dan jangan membagikannya kepada siapa pun.</p></div><div className="auth"><div className="authbrand"><img className="brand-logo auth-logo" src={workspace?.logo_url || "/lontar-sewu-logo.png"} alt="Logo Edu Wisata Lontar Sewu"/> MODUDECK POS</div><div className="kicker">RESET PASSWORD</div><h2>Password baru</h2><p className="sub">Buat password baru untuk melanjutkan masuk ke toko.</p><form onSubmit={completePasswordReset}><label>Password baru<div className="input"><LockKeyhole/><input required minLength={12} type="password" autoComplete="new-password" value={newPassword} onChange={e=>setNewPassword(e.target.value)} placeholder="Minimal 12 karakter"/></div></label><label>Ulangi password baru<div className="input"><LockKeyhole/><input required minLength={12} type="password" autoComplete="new-password" value={confirmNewPassword} onChange={e=>setConfirmNewPassword(e.target.value)} placeholder="Ulangi password baru"/></div></label><button className="submit" disabled={!isSupabaseConfigured||busy}>{busy?'Menyimpan...':'Simpan password baru'} <ArrowRight size={17}/></button>{notice&&<p className="notice" role="status">{notice}</p>}</form><div className="secure"><LockKeyhole size={13}/> Password hanya diketahui pemilik akun.</div></div><div className="under"><Check size={14}/> Tautan reset hanya dapat digunakan melalui email terdaftar</div></section><footer><span>© 2026 MODUDECK POS</span><span>Simple tools. Better business.</span></footer></main>

  if (session) return <main className="app-shell" style={{ "--md-primary": workspace?.primary_color || "#166534", "--md-accent": workspace?.accent_color || "#84cc16" } as React.CSSProperties}>
    <aside className="sidebar"><a className="side-brand" href="#"><img className="brand-logo" src={workspace?.logo_url || "/lontar-sewu-logo.png"} alt="Logo Edu Wisata Lontar Sewu"/><span>MODUDECK <i>POS</i></span></a><div className="side-label">MENU UTAMA</div><nav>{visibleNav.map(item => { const Icon = item.icon; return <button key={item.id} className={page === item.id ? 'nav-item selected' : 'nav-item'} onClick={() => { setPage(item.id); setSearch('') }}><Icon size={18}/>{item.label}{item.id === 'products' && <span className="nav-count">{products.length}</span>}</button> })}</nav><div className="side-bottom"><div className="store-mini"><Store size={17}/><span><b>{workspace?.name || 'Memuat toko...'}</b><small>Workspace toko</small></span></div><button className="nav-item" onClick={signOut}><LogOut size={18}/>Keluar</button></div></aside>
    <div className="main-area"><header className="dash-top"><div><span className="mobile-brand"><img src={workspace?.logo_url || "/lontar-sewu-logo.png"} alt=""/> MODUDECK POS</span><small>WORKSPACE / {workspace?.name || 'TOKO'}</small></div><div className="top-actions">{workspaceOptions.length > 1 && <label className="workspace-switcher-label"><span className="sr-only">Pilih workspace</span><select className="workspace-switcher" value={workspace?.id || ''} onChange={e=>switchWorkspace(e.target.value)} aria-label="Pilih workspace">{workspaceOptions.map(option=><option key={option.id} value={option.id}>{option.name}</option>)}</select></label>}<span className="role-pill">{currentRole.toUpperCase()}</span><button className="avatar" title={session.user.email || 'Akun'}>{(session.user.email || 'U').slice(0,1).toUpperCase()}</button></div></header>
      <main className="dash-content">{!canAccessPage(currentRole, page) ? <section className="panel"><h2>Akses menu tidak tersedia</h2><p className="hint">Role akun ini tidak memiliki akses ke menu tersebut.</p></section> : <><div className="page-heading"><div><div className="date-label">RUANG KERJA TOKO</div><h1>{page === 'dashboard' ? 'Dashboard' : nav.find(n => n.id === page)?.label}</h1><p>{page === 'dashboard' ? 'Pantau aktivitas dan kondisi tokomu hari ini.' : page === 'products' ? 'Atur katalog, harga, dan persediaan produk.' : page === 'cashier' ? 'Area transaksi penjualan.' : page === 'users' ? 'Kelola akses orang di dalam tokomu.' : page === 'reports' ? 'Ringkasan performa bisnis.' : 'Informasi dan preferensi tokomu.'}</p></div></div>
      {notice && <div className="inline-notice"><AlertCircle size={16}/>{notice}<button onClick={() => setNotice('')}><X size={15}/></button></div>}
      {page === 'dashboard' && <>
        <div className="dashboard-workspace-banner">{workspace?.banner_url && <img className="dashboard-workspace-banner-image" src={workspace.banner_url} alt="Banner workspace"/>}<span className="dashboard-workspace-role">{currentRole.toUpperCase()}</span></div><div className="dashboard-workspace-caption"><span className="dashboard-workspace-mark"><img src={workspace?.logo_url || "/lontar-sewu-logo.png"} alt="Logo workspace"/></span><div><small>SELAMAT DATANG DI WORKSPACE</small><strong>{workspace?.name || 'Toko Anda'}</strong><span>{workspace?.tagline || "Ringkasan aktivitas dan operasional usaha"}</span></div></div>
        <div className="stats-grid dashboard-stats">
          <article className="stat-card"><div className="stat-top"><span>Omzet bulan ini</span><Wallet/></div><strong>{money(reportRevenue)}</strong><small>{activeSales.length} transaksi berhasil</small></article>
          <article className="stat-card"><div className="stat-top"><span>Total produk</span><Package/></div><strong>{products.length}</strong><small>Produk terdaftar di katalog</small></article>
          <article className="stat-card"><div className="stat-top"><span>Stok menipis</span><Boxes/></div><strong>{lowStock.length}</strong><small>Produk dengan stok 5 atau kurang</small></article>
          <article className="stat-card"><div className="stat-top"><span>Estimasi laba kotor</span><TrendingUp/></div><strong>{money(reportProfit)}</strong><small>Margin {reportMargin.toFixed(1)}% bulan ini</small></article>
        </div>
        <div className="dashboard-visual-grid">
          <section className="panel dashboard-chart-panel">
            <div className="panel-head"><div><h2>Ringkasan penjualan</h2><p>Omzet harian selama 7 hari terakhir · data bulan berjalan</p></div><span className="dashboard-chart-icon"><TrendingUp size={18}/></span></div>
            <div className="dashboard-chart-total"><strong>{money(dashboardDailySales.reduce((sum, day) => sum + day.total, 0))}</strong><span>Omzet 7 hari terakhir</span></div>
            <div className="dashboard-bars" role="img" aria-label="Grafik omzet penjualan tujuh hari terakhir">
              {dashboardDailySales.map(day => <div className="dashboard-bar-column" key={day.key}><div className="dashboard-bar-track"><span className="dashboard-bar" style={{height: day.total > 0 ? `${Math.max(8, day.total / dashboardMaxSales * 100)}%` : '3px'}} title={money(day.total)} /></div><small>{day.label}</small><b>{day.total ? money(day.total) : '—'}</b></div>)}
            </div>
          </section>
          <section className="panel dashboard-inventory-panel">
            <div className="panel-head"><div><h2>Ringkasan persediaan</h2><p>Nilai stok yang tercatat saat ini.</p></div><Boxes size={19}/></div>
            <div className="inventory-highlight"><span>Nilai modal persediaan</span><strong>{money(inventoryValue)}</strong></div>
            <div className="inventory-highlight secondary"><span>Potensi nilai jual</span><strong>{money(retailValue)}</strong></div>
            <div className="inventory-foot"><span>{products.length} produk terdaftar</span><span>{lowStock.length} perlu restock</span></div>
            <button className="dashboard-link" onClick={() => setPage('products')}>{canManageProducts ? 'Kelola produk' : 'Lihat produk'} <ArrowRight size={15}/></button>
          </section>
        </div>
        <div className="content-grid dashboard-lower-grid">
          <section className="panel"><div className="panel-head"><div><h2>Produk pilihan</h2><p>Produk terbaru di katalog tokomu.</p></div><button className="text-btn" onClick={() => setPage('products')}>Lihat semua <ArrowRight size={14}/></button></div>
            {products.length === 0 ? <div className="empty-state"><Package size={28}/><b>Belum ada produk</b><span>Tambahkan produk pertama untuk mulai mengelola katalog.</span>{canManageProducts && <button className="primary-btn" onClick={openNewProduct}><Plus size={16}/> Tambah produk</button>}</div> : <div className="dashboard-product-list">{products.slice(0,4).map(p => <div className="dashboard-product-row" key={p.id}>{p.image_url ? <img src={p.image_url} alt={p.name} loading="lazy"/> : <span className="dashboard-product-placeholder"><Package size={18}/></span>}<div className="dashboard-product-info"><b>{p.name}</b><small>{p.category || p.sku || 'Produk'}</small></div><div className="dashboard-product-meta"><b>{money(p.price)}</b><small className={p.stock <= 5 ? 'low-text' : ''}>Stok {p.stock}</small></div></div>)}</div>}
          </section>
          <section className="panel"><div className="panel-head"><div><h2>Perlu diperhatikan</h2><p>Kondisi persediaan toko.</p></div><Activity size={19}/></div>{lowStock.length ? <div className="alert-list">{lowStock.slice(0,6).map(p => <div className="alert-row" key={p.id}><span className="alert-dot"/><span><b>{p.name}</b><small>Stok tersisa {p.stock}</small></span>{canManageProducts && <button onClick={() => { setPage('products'); openEditProduct(p) }}>Atur</button>}</div>)}</div> : <div className="calm-state"><Check size={22}/><b>Stok aman</b><span>Belum ada produk dengan stok 5 atau kurang.</span></div>}<div className="quick-actions">{canManageProducts && <button onClick={openNewProduct}><Plus size={16}/>Tambah produk</button>}<button onClick={() => setPage('reports')}><BarChart3 size={16}/>Lihat laporan</button></div></section>
        </div>
      </>}
      {page === 'products' && <>
        <div className="product-overview-stats">
          <div><span className="product-overview-icon"><Package size={17}/></span><span><small>Total produk</small><b>{products.length}</b></span></div>
          <div><span className="product-overview-icon warning"><Boxes size={17}/></span><span><small>Stok menipis</small><b>{lowStock.length}</b></span></div>
          <div><span className="product-overview-icon danger"><AlertCircle size={17}/></span><span><small>Stok habis</small><b>{outOfStockCount}</b></span></div>
          {canManageProducts && <div><span className="product-overview-icon value"><Wallet size={17}/></span><span><small>Nilai persediaan</small><b>{money(inventoryValue)}</b></span></div>}
        </div>
        <section className="panel products-panel product-catalog-panel">
          <div className="product-catalog-heading"><div><h2>Katalog produk</h2><p>{canManageProducts ? "Kelola foto, harga, dan persediaan produk tokomu." : "Lihat katalog, harga jual, dan ketersediaan produk."}</p></div><div className="product-catalog-tools"><div className="search-box"><Search size={16}/><input value={search} onChange={e => setSearch(e.target.value)} placeholder="Cari nama, SKU, kategori..."/></div>{canManageProducts && <button className="primary-btn" onClick={openNewProduct}><Plus size={16}/> Tambah produk</button>}</div></div>
          <div className="product-category-row" aria-label="Filter kategori produk">{productCategories.map(category => <button key={category} className={productCategory===category?'active':''} onClick={()=>setProductCategory(category)}>{category}</button>)}</div>
          {loadingData ? <div className="empty-state">Memuat produk...</div> : catalogProducts.length === 0 ? <div className="empty-state"><Package size={28}/><b>{search || productCategory !== 'Semua' ? 'Produk tidak ditemukan' : 'Katalog masih kosong'}</b><span>{search || productCategory !== 'Semua' ? 'Coba kata pencarian atau kategori lain.' : 'Tambahkan produk untuk mengisi katalog.'}</span>{!search && canManageProducts && <button className="primary-btn" onClick={openNewProduct}><Plus size={16}/> Tambah produk</button>}</div> : <div className="product-catalog-grid">{catalogProducts.map(p => <article className="product-catalog-card" key={p.id}>
            <div className="product-catalog-photo">{p.image_url ? <img src={p.image_url} alt={p.name} loading="lazy"/> : <span><Package size={30}/></span>}<span className={p.stock<=0?'catalog-stock out':p.stock<=5?'catalog-stock low':'catalog-stock'}>{p.stock<=0?'Stok habis':p.stock<=5?'Stok menipis':'Stok '+p.stock}</span></div>
            <div className="product-catalog-info"><div className="product-catalog-category">{p.category || 'Umum'}</div><h3>{p.name}</h3><small>{p.sku || 'SKU belum diisi'}</small><div className="product-catalog-price"><strong>{money(p.price)}</strong>{canManageProducts && <span>Modal {money(p.cost)}</span>}</div>{canManageProducts && <div className="product-catalog-actions"><button onClick={()=>openEditProduct(p)}><Pencil size={14}/> Edit produk</button><button className="delete" onClick={()=>deleteProduct(p)} aria-label={'Hapus '+p.name}><Trash2 size={14}/></button></div>}</div>
          </article>)}</div>}
        </section>
      </>}
      {page === 'cashier' && <section className="cashier-layout">
        <div className="panel cashier-products"><div className="panel-head"><div><h2>Pilih produk</h2><p>Sentuh produk untuk memasukkannya ke keranjang.</p></div><span className="role-pill">{filteredProducts.length} PRODUK</span></div><div className="search-box cashier-search"><Search size={16}/><input value={search} onChange={e => setSearch(e.target.value)} placeholder="Cari nama atau SKU produk..."/></div>
          {filteredProducts.length === 0 ? <div className="empty-state"><Package size={28}/><b>Produk tidak tersedia</b><span>Tambahkan produk aktif melalui menu Produk.</span></div> : <div className="cashier-product-grid">{filteredProducts.map(p => <button className="cashier-product" key={p.id} disabled={p.stock < 1} onClick={() => addToCart(p)}>{p.image_url ? <img className="cashier-product-image" src={p.image_url} alt={p.name} loading="lazy"/> : <span className="product-icon"><Package size={20}/></span>}<b>{p.name}</b><small>{p.sku || p.category || 'Produk'}</small><strong>{money(p.price)}</strong><span className={p.stock < 1 ? 'product-stock out' : 'product-stock'}>{p.stock < 1 ? 'Stok habis' : 'Stok ' + p.stock}</span></button>)}</div>}
        </div>
        <div className="panel cart-panel"><div className="panel-head"><div><h2>Keranjang</h2><p>{cart.length} jenis produk</p></div><button className="text-btn" onClick={() => setCart([])} disabled={cart.length === 0}>Kosongkan</button></div>
          {cart.length === 0 ? <div className="cart-empty"><ShoppingCart size={28}/><b>Keranjang masih kosong</b><span>Pilih produk di sebelah kiri untuk memulai transaksi.</span></div> : <div className="cart-lines">{cart.map(line => <div className="cart-line" key={line.product.id}><div className="cart-line-info"><b>{line.product.name}</b><small>{money(line.product.price)} / item</small><strong>{money(line.product.price * line.quantity)}</strong></div><div className="qty-control"><button onClick={() => changeCartQuantity(line.product.id,line.quantity-1)} aria-label="Kurangi">−</button><b>{line.quantity}</b><button onClick={() => changeCartQuantity(line.product.id,line.quantity+1)} disabled={line.quantity >= line.product.stock} aria-label="Tambah">+</button></div></div>)}</div>}
          <div className="checkout-summary"><div><span>Subtotal</span><b>{money(cartSubtotal)}</b></div><label>Diskon (Rp)<input type="number" min="0" step="1" value={discount} onChange={e => setDiscount(e.target.value)}/></label><div className="total-row"><span>Total bayar</span><strong>{money(cartTotal)}</strong></div><label>Metode pembayaran<select value={paymentMethod} onChange={e => setPaymentMethod(e.target.value as typeof paymentMethod)}><option value="cash">Tunai</option><option value="qris">QRIS</option><option value="transfer">Transfer</option><option value="debit">Kartu debit</option></select></label>{paymentMethod === 'cash' && <label>Uang diterima (Rp)<input type="number" min="0" step="1" value={cashReceived} onChange={e => setCashReceived(e.target.value)} placeholder="Masukkan uang dari pelanggan"/></label>}{paymentMethod === 'cash' && <div className="change-row"><span>Kembalian</span><b>{money(Math.max(0,receivedValue-cartTotal))}</b></div>}<button className="checkout-btn" onClick={completeCheckout} disabled={cart.length === 0 || checkoutBusy || (paymentMethod === 'cash' && receivedValue < cartTotal)}>{checkoutBusy ? 'Memproses transaksi...' : 'Selesaikan pembayaran' } <ArrowRight size={17}/></button><small className="checkout-note">Stok akan berkurang otomatis setelah transaksi berhasil disimpan.</small></div>
        </div>
      </section>}
      {page === 'users' && <><section className="panel"><div className="panel-head"><div><h2>Undang anggota toko</h2><p>Kirim undangan akses workspace melalui email.</p></div></div>{canManageMembers ? <><div className="filter-tabs"><button type="button" className={accountMode === 'invite' ? 'active' : ''} onClick={() => setAccountMode('invite')}>Undang melalui email</button>{currentRole === 'owner' && <button type="button" className={accountMode === 'create' ? 'active' : ''} onClick={() => setAccountMode('create')}>Buat akun langsung</button>}</div><form onSubmit={inviteMember} className="form-grid"><label>Nama pengguna<input value={inviteFullName} onChange={e => setInviteFullName(e.target.value)} placeholder="Nama lengkap" maxLength={120}/></label><label>Email<input type="email" value={inviteEmail} onChange={e => setInviteEmail(e.target.value)} placeholder="nama@email.com" required/></label><label>Peran<select value={inviteRole} onChange={e => setInviteRole(e.target.value as 'admin'|'hrd'|'finance'|'cashier'|'warehouse')}><option value="cashier">Kasir</option><option value="warehouse">Gudang</option>{currentRole === 'owner' && <><option value="admin">Admin</option><option value="hrd">HRD</option><option value="finance">Finance</option></>}</select></label>{accountMode === 'create' && <label>Password awal<input type="password" value={initialPassword} onChange={e => setInitialPassword(e.target.value)} minLength={12} autoComplete="new-password" placeholder="Minimal 12 karakter" required/><small className="hint">Berikan password ini secara pribadi kepada pengguna. Minta pengguna menggantinya setelah login.</small></label>}<button className="primary-btn" type="submit" disabled={inviteBusy}>{inviteBusy ? 'Memproses...' : accountMode === 'create' ? 'Buat akun' : 'Kirim undangan'} <Mail size={16}/></button><p className="hint">{accountMode === 'create' ? 'Akun akan langsung aktif dan dapat login menggunakan email serta password awal.' : 'Pengguna akan menerima email undangan untuk menyelesaikan pendaftaran.'}</p></form></> : <p className="hint">Hanya Owner dan Admin yang dapat mengundang anggota.</p>}</section><section className="panel"><div className="panel-head"><div><h2>Anggota toko</h2><p>{members.length} akun terdaftar di workspace ini. {currentRole === 'owner' ? 'Owner dapat mengubah nama dan role anggota.' : 'Hubungi Owner untuk perubahan nama atau role.'}</p></div></div>{editingMember && <form onSubmit={saveMember} className="form-grid" style={{marginBottom:20,padding:16,border:'1px solid #dbe5dc',borderRadius:12}}><div><b>Edit anggota</b><p className="hint">{editingMember.user_id}</p></div><label>Nama lengkap<input value={memberName} onChange={e=>setMemberName(e.target.value)} maxLength={120} required/></label><label>Role<select value={memberRole} onChange={e=>setMemberRole(e.target.value as 'admin'|'hrd'|'finance'|'cashier'|'warehouse')}><option value="admin">Admin</option><option value="hrd">HRD</option><option value="finance">Finance</option><option value="cashier">Kasir</option><option value="warehouse">Gudang</option></select></label><div style={{display:'flex',gap:8}}><button className="primary-btn" disabled={memberSaving}>{memberSaving?'Menyimpan...':'Simpan perubahan'}</button><button type="button" className="secondary-btn" onClick={()=>setEditingMember(null)}>Batal</button></div></form>}<div className="table-wrap"><table><thead><tr><th>NAMA / USER ID</th>{currentRole === 'owner' && <th>EMAIL LOGIN</th>}<th>PERAN</th><th>BERGABUNG</th>{currentRole === 'owner' && <th>AKSI</th>}</tr></thead><tbody>{members.map(m => <tr key={m.id}><td><b>{actorProfiles[m.user_id] || (m.user_id === session.user.id ? 'Akun saya' : 'Nama belum tersedia')}</b><small>{m.user_id}</small></td>{currentRole === 'owner' && <td>{memberEmails[m.user_id] || 'Email tidak tersedia'}</td>}<td><span className="role-pill">{m.role.toUpperCase()}</span></td><td>{new Date(m.created_at).toLocaleDateString('id-ID')}</td>{currentRole === 'owner' && <td>{m.role !== 'owner' && <div style={{display:'flex',gap:6}}><button type="button" className="icon-btn" title="Edit nama dan role" onClick={()=>{setEditingMember(m);setMemberName(actorProfiles[m.user_id] || '');setMemberRole(m.role as 'admin'|'hrd'|'finance'|'cashier'|'warehouse')}}><Pencil size={15}/></button><button type="button" className="icon-btn" title="Kirim reset password" disabled={memberResetting !== null} onClick={()=>sendMemberPasswordReset(m)}>{memberResetting === m.user_id ? '...' : <Mail size={15}/>}</button></div>}</td>}</tr>)}</tbody></table></div></section></>}
      {page === 'reports' && <><section className="panel report-filter-panel"><div className="panel-head"><div><h2>Periode laporan</h2><p>Pilih tanggal untuk melihat omzet dan laba kotor.</p></div><button className="text-btn" onClick={exportReportCsv} disabled={loadingData || sales.length === 0}><ClipboardList size={15}/> Ekspor CSV</button></div><div style={{display:'flex',gap:12,alignItems:'end',flexWrap:'wrap'}}><label style={{display:'grid',gap:6,fontSize:12,color:'var(--muted,#64748b)'}}>Dari tanggal<input type="date" value={reportStart} max={reportEnd} onChange={e => setReportStart(e.target.value)} style={{padding:'10px 12px',border:'1px solid #dbe2e8',borderRadius:10,background:'#fff',color:'#17212b'}}/></label><label style={{display:'grid',gap:6,fontSize:12,color:'var(--muted,#64748b)'}}>Sampai tanggal<input type="date" value={reportEnd} min={reportStart} max={localDateValue(new Date())} onChange={e => setReportEnd(e.target.value)} style={{padding:'10px 12px',border:'1px solid #dbe2e8',borderRadius:10,background:'#fff',color:'#17212b'}}/></label><button className="secondary-btn" onClick={() => { setReportStart(monthStartValue()); setReportEnd(localDateValue(new Date())) }}>Bulan ini</button><button className="secondary-btn" onClick={() => { const end = new Date(); const start = new Date(); start.setDate(start.getDate()-6); setReportStart(localDateValue(start)); setReportEnd(localDateValue(end)) }}>7 hari</button><button className="secondary-btn" onClick={() => { setReportStart(localDateValue(new Date())); setReportEnd(localDateValue(new Date())) }}>Hari ini</button></div></section><div className="stats-grid report-stats"><article className="stat-card"><div className="stat-top"><span>Total transaksi</span><ClipboardList/></div><strong>{activeSales.length}</strong><small>Transaksi aktif dalam periode</small></article><article className="stat-card"><div className="stat-top"><span>Omzet bersih</span><Wallet/></div><strong>{money(reportRevenue)}</strong><small>Setelah diskon transaksi</small></article><article className="stat-card"><div className="stat-top"><span>Modal barang terjual</span><Boxes/></div><strong>{money(reportCost)}</strong><small>Berdasarkan harga modal produk</small></article><article className="stat-card"><div className="stat-top"><span>Laba kotor</span><TrendingUp/></div><strong>{money(reportProfit)}</strong><small>Margin {reportMargin.toFixed(1)}%</small></article><article className="stat-card"><div className="stat-top"><span>Pengeluaran toko</span><ReceiptText/></div><strong>{money(reportExpenseTotal)}</strong><small>Biaya operasional periode ini</small></article><article className="stat-card"><div className="stat-top"><span>Estimasi laba bersih</span><CircleDollarSign/></div><strong>{money(reportNetProfit)}</strong><small>Laba kotor dikurangi pengeluaran</small></article></div><section className="panel products-panel"><div className="panel-head"><div><h2>Produk terlaris</h2><p>Urutan berdasarkan jumlah unit terjual.</p></div></div>{bestSellers.length === 0 ? <div className="empty-state"><Boxes size={26}/><b>Belum ada data produk terjual</b><span>Data akan muncul setelah ada transaksi dalam periode ini.</span></div> : <div className="table-wrap"><table><thead><tr><th>PRODUK</th><th>UNIT TERJUAL</th><th>NILAI PENJUALAN</th></tr></thead><tbody>{bestSellers.map(item => <tr key={item.name}><td><b>{item.name}</b></td><td>{item.quantity}</td><td>{money(item.revenue)}</td></tr>)}</tbody></table></div>}</section><section className="panel products-panel"><div className="panel-head"><div><h2>Riwayat transaksi</h2><p>{sales.length} transaksi pada periode terpilih.</p></div><button className="text-btn" onClick={() => void loadData()}><Activity size={14}/> Segarkan</button></div>{loadingData ? <div className="empty-state">Memuat laporan...</div> : sales.length === 0 ? <div className="empty-state"><ClipboardList size={28}/><b>Belum ada transaksi</b><span>Belum ada transaksi pada rentang tanggal ini.</span></div> : <div className="table-wrap"><table><thead><tr><th>NO. STRUK</th><th>WAKTU</th><th>PEMBAYARAN</th><th>TOTAL</th><th>STATUS</th><th>AKSI</th></tr></thead><tbody>{sales.map(s => <tr key={s.id}><td><b>{s.invoice_no}</b></td><td>{new Date(s.created_at).toLocaleString('id-ID',{dateStyle:'medium',timeStyle:'short'})}</td><td>{({cash:'Tunai',qris:'QRIS',transfer:'Transfer',debit:'Kartu debit'} as Record<string,string>)[s.payment_method] || s.payment_method}</td><td><b>{money(Number(s.total))}</b></td><td><span className={s.status==='voided'?'role-pill':'stock'}>{s.status==='voided'?'Dibatalkan':'Berhasil'}</span>{s.status==='voided' && s.void_reason && <small>{s.void_reason}</small>}</td><td>{s.status==='completed' && <button className="icon-btn danger" disabled={saving} onClick={()=>void voidSale(s)} title="Batalkan transaksi"><X size={14}/></button>}</td></tr>)}</tbody></table></div>}</section></>}
      {page === 'shifts' && <><section className="panel products-panel"><div className="panel-head"><div><h2>Shift kasir</h2><p>Catat modal awal dan cocokkan uang tunai saat tutup shift.</p></div><span className={activeShift ? 'stock' : 'role-pill'}>{activeShift ? 'SHIFT BERJALAN' : 'BELUM ADA SHIFT'}</span></div>{activeShift ? <><div className="stats-grid report-stats"><article className="stat-card"><div className="stat-top"><span>Modal awal</span><Wallet/></div><strong>{money(Number(activeShift.opening_cash))}</strong><small>Uang kas saat mulai</small></article><article className="stat-card"><div className="stat-top"><span>Mulai</span><Clock/></div><strong>{new Date(activeShift.opened_at).toLocaleTimeString('id-ID',{hour:'2-digit',minute:'2-digit'})}</strong><small>{new Date(activeShift.opened_at).toLocaleDateString('id-ID')}</small></article></div><form className="shift-close-form" onSubmit={e => {e.preventDefault();void closeShift()}}><h3>Tutup shift</h3><p>Hitung uang tunai di laci, lalu masukkan jumlah fisiknya.</p><label>Uang fisik saat tutup (Rp)<input type="number" min="0" step="1" required value={countedCash} onChange={e => setCountedCash(e.target.value)} placeholder="Contoh: 250000"/></label><label>Catatan (opsional)<input value={closingNote} onChange={e => setClosingNote(e.target.value)} placeholder="Catatan pergantian shift"/></label><button className="primary-btn" disabled={saving}>{saving ? 'Memproses...' : 'Tutup dan hitung selisih kas'}</button></form></> : <form className="shift-close-form" onSubmit={e => {e.preventDefault();void openShift()}}><h3>Buka shift baru</h3><p>Masukkan uang modal awal yang tersedia di laci kasir.</p><label>Modal awal (Rp)<input type="number" min="0" step="1" value={openingCash} onChange={e => setOpeningCash(e.target.value)}/></label><button className="primary-btn" disabled={saving}>{saving ? 'Memproses...' : 'Buka shift kasir'}</button></form>}</section><section className="panel products-panel"><div className="panel-head"><div><h2>Riwayat shift</h2><p>50 shift terakhir.</p></div></div>{shifts.length === 0 ? <div className="empty-state">Belum ada riwayat shift.</div> : <div className="table-wrap"><table><thead><tr><th>MULAI</th><th>MODAL AWAL</th><th>STATUS</th><th>UANG FISIK</th><th>SELISIH</th></tr></thead><tbody>{shifts.map(shift => <tr key={shift.id}><td>{new Date(shift.opened_at).toLocaleString('id-ID')}</td><td>{money(Number(shift.opening_cash))}</td><td><span className={shift.status==='open'?'stock':'role-pill'}>{shift.status==='open'?'Berjalan':'Ditutup'}</span></td><td>{shift.counted_cash===null?'-':money(Number(shift.counted_cash))}</td><td>{shift.cash_difference===null?'-':money(Number(shift.cash_difference))}</td></tr>)}</tbody></table></div>}</section></>}
      {page === 'expenses' && <><section className="panel products-panel"><div className="panel-head"><div><h2>Catat pengeluaran</h2><p>Masukkan biaya operasional toko agar laba bersih lebih akurat.</p></div></div><form className="expense-form" onSubmit={addExpense}><label>Kategori<select value={expenseForm.category} onChange={e=>setExpenseForm({...expenseForm,category:e.target.value})}><option>Operasional</option><option>Belanja stok</option><option>Listrik dan air</option><option>Transportasi</option><option>Sewa</option><option>Lainnya</option></select></label><label>Keterangan<input required value={expenseForm.description} onChange={e=>setExpenseForm({...expenseForm,description:e.target.value})} placeholder="Contoh: Beli kantong plastik"/></label><label>Nominal (Rp)<input required type="number" min="1" step="1" value={expenseForm.amount} onChange={e=>setExpenseForm({...expenseForm,amount:e.target.value})} placeholder="0"/></label><label>Metode pembayaran<select value={expenseForm.payment_method} onChange={e=>setExpenseForm({...expenseForm,payment_method:e.target.value})}><option value="cash">Tunai</option><option value="qris">QRIS</option><option value="transfer">Transfer</option><option value="debit">Kartu debit</option></select></label><button className="primary-btn" disabled={expenseSaving}>{expenseSaving?'Menyimpan...':'Simpan pengeluaran'}</button></form></section><section className="panel products-panel"><div className="panel-head"><div><h2>Riwayat pengeluaran</h2><p>{expenses.length} catatan dalam periode laporan terpilih.</p></div><b>{money(activeExpenses.reduce((sum,e)=>sum+Number(e.amount),0))}</b></div>{expenses.length===0?<div className="empty-state"><ReceiptText size={26}/><b>Belum ada pengeluaran</b><span>Catatan pengeluaran akan muncul di sini.</span></div>:<div className="table-wrap"><table><thead><tr><th>TANGGAL</th><th>KATEGORI</th><th>KETERANGAN</th><th>PEMBAYARAN</th><th>NOMINAL</th><th>STATUS / KOREKSI</th></tr></thead><tbody>{expenses.map(expense=><tr key={expense.id}><td>{new Date(expense.expense_date+'T00:00:00').toLocaleDateString('id-ID')}</td><td>{expense.category}</td><td>{expense.description}</td><td>{({cash:'Tunai',qris:'QRIS',transfer:'Transfer',debit:'Kartu debit'} as Record<string,string>)[expense.payment_method]||expense.payment_method}</td><td><b>{money(Number(expense.amount))}</b></td><td><span className={expense.status==='voided'?'role-pill':'stock'}>{expense.status==='voided'?'Dibatalkan':'Aktif'}</span>{expense.status==='voided' && expense.void_reason && <small>{expense.void_reason}</small>}{expense.status==='active' && expense.payment_method!=='cash' && <button className="icon-btn danger" disabled={expenseSaving} onClick={()=>void voidExpense(expense)} title="Koreksi pengeluaran"><X size={14}/></button>}</td></tr>)}</tbody></table></div>}</section></>}
      {page === 'audit' && <section className="panel products-panel"><div className="panel-head"><div><h2>Riwayat aktivitas</h2><p>300 aktivitas terbaru pada workspace ini. Riwayat tidak dapat diedit dari aplikasi.</p></div><button className="text-btn" onClick={() => void loadData()}><Activity size={14}/> Segarkan</button></div>{activityAudit.length === 0 ? <div className="empty-state"><ClipboardList size={28}/><b>Belum ada aktivitas atau akses dibatasi</b><span>Riwayat ini hanya dapat dibaca owner dan admin workspace.</span></div> : <div className="table-wrap"><table><thead><tr><th>WAKTU</th><th>MODUL</th><th>AKTIVITAS</th><th>PELAKU</th><th>DATA</th><th>DETAIL PERUBAHAN</th></tr></thead><tbody>{activityAudit.map(row => <tr key={row.id}><td>{new Date(row.occurred_at).toLocaleString('id-ID')}</td><td>{({products:'Produk',sales:'Penjualan',expenses:'Pengeluaran',cash_shifts:'Shift kasir',memberships:'Pengguna'} as Record<string,string>)[row.table_name] || row.table_name}</td><td><span className="role-pill">{row.action==='INSERT'?'Tambah':row.action==='UPDATE'?'Ubah':'Hapus'}</span></td><td><small>{row.actor_id ? (row.actor_name_snapshot || actorProfiles[row.actor_id] || (row.actor_id === session?.user.id ? 'Anda' : 'Nama belum tersedia')) : 'Sistem / tidak diketahui'}{row.actor_id ? <><br/><small>{row.actor_id}</small></> : null}</small></td><td><b>{auditRecordLabel(row)}</b><br/><small>{row.record_id}</small></td><td><details><summary>Lihat perubahan</summary><div style={{minWidth:260,maxWidth:440,padding:'8px 0'}}>{auditChangedFields(row).length === 0 ? <small>Tidak ada rincian field yang berubah.</small> : auditChangedFields(row).map(change => <div key={change.key} style={{padding:'6px 0',borderBottom:'1px solid #e5e7eb'}}><b>{change.key}</b><div><small>Sebelum: {auditValue(change.before)}</small></div><div><small>Sesudah: {auditValue(change.after)}</small></div></div>)}</div></details></td></tr>)}</tbody></table></div>}</section>}

      {page === 'hr' && <>
        <section className="panel products-panel"><div className="panel-head"><div><h2>Data pegawai</h2><p>Master data pegawai per workspace. Informasi kompensasi dikelola terpisah oleh Finance, Owner, atau Admin.</p></div><span className="role-pill">{hrEmployees.length} PEGAWAI</span></div><form className="expense-form" onSubmit={addHrEmployee}><label>Kode pegawai<input required value={hrForm.employee_code} onChange={e=>setHrForm({...hrForm,employee_code:e.target.value})} placeholder="PGW-001"/></label><label>Nama lengkap<input required value={hrForm.full_name} onChange={e=>setHrForm({...hrForm,full_name:e.target.value})} placeholder="Nama pegawai"/></label><label>Jabatan<input value={hrForm.position} onChange={e=>setHrForm({...hrForm,position:e.target.value})} placeholder="Kasir / Supervisor"/></label><label>Divisi / Unit<input value={hrForm.department} onChange={e=>setHrForm({...hrForm,department:e.target.value})} placeholder="Operasional"/></label><label>Email<input type="email" value={hrForm.email} onChange={e=>setHrForm({...hrForm,email:e.target.value})}/></label><label>Telepon<input value={hrForm.phone} onChange={e=>setHrForm({...hrForm,phone:e.target.value})}/></label><label>Tanggal masuk<input type="date" value={hrForm.hire_date} onChange={e=>setHrForm({...hrForm,hire_date:e.target.value})}/></label><button className="primary-btn" disabled={hrSaving}>{hrSaving?'Menyimpan...':'Tambah pegawai'}</button></form></section>
        <section className="panel products-panel"><div className="panel-head"><div><h2>Absensi harian</h2><p>Pencatatan manual oleh Owner/Admin/HRD. Satu pegawai satu catatan per tanggal.</p></div><span className="role-pill">{hrAttendance.length} CATATAN</span></div>
          {payrollEmployees.filter(e=>e.employment_status==='active').length===0?<div className="empty-state">Tambahkan pegawai aktif terlebih dahulu.</div>:<form className="expense-form" onSubmit={addHrAttendance}>
            <label>Pegawai<select required value={hrAttendanceForm.employee_id} onChange={e=>setHrAttendanceForm({...hrAttendanceForm,employee_id:e.target.value})}><option value="">Pilih pegawai</option>{hrEmployees.filter(e=>e.employment_status==='active').map(e=><option key={e.id} value={e.id}>{e.employee_code} — {e.full_name}</option>)}</select></label>
            <label>Tanggal<input type="date" required value={hrAttendanceForm.attendance_date} onChange={e=>setHrAttendanceForm({...hrAttendanceForm,attendance_date:e.target.value})}/></label>
            <label>Status<select value={hrAttendanceForm.status} onChange={e=>setHrAttendanceForm({...hrAttendanceForm,status:e.target.value as HrAttendance['status']})}><option value="present">Hadir</option><option value="late">Terlambat</option><option value="absent">Tidak hadir</option><option value="sick">Sakit</option><option value="permission">Izin</option><option value="leave">Cuti</option></select></label>
            <label>Jam masuk<input type="time" value={hrAttendanceForm.check_in} onChange={e=>setHrAttendanceForm({...hrAttendanceForm,check_in:e.target.value})}/></label><label>Jam pulang<input type="time" value={hrAttendanceForm.check_out} onChange={e=>setHrAttendanceForm({...hrAttendanceForm,check_out:e.target.value})}/></label><label>Catatan<input value={hrAttendanceForm.note} onChange={e=>setHrAttendanceForm({...hrAttendanceForm,note:e.target.value})} placeholder="Opsional"/></label>
            <button className="primary-btn" disabled={hrOperationSaving}>{hrOperationSaving?'Menyimpan...':'Simpan absensi'}</button>
          </form>}
          <div className="table-wrap"><table><thead><tr><th>TANGGAL</th><th>PEGAWAI</th><th>STATUS</th><th>MASUK</th><th>PULANG</th><th>CATATAN</th></tr></thead><tbody>{hrAttendance.map(a=><tr key={a.id}><td>{new Date(a.attendance_date+'T00:00:00').toLocaleDateString('id-ID')}</td><td>{hrEmployees.find(e=>e.id===a.employee_id)?.full_name||'Pegawai'}</td><td><span className="status-chip">{({present:'Hadir',late:'Terlambat',absent:'Tidak hadir',sick:'Sakit',permission:'Izin',leave:'Cuti'} as Record<string,string>)[a.status]}</span></td><td>{a.check_in_at?new Date(a.check_in_at).toLocaleTimeString('id-ID',{hour:'2-digit',minute:'2-digit'}):'—'}</td><td>{a.check_out_at?new Date(a.check_out_at).toLocaleTimeString('id-ID',{hour:'2-digit',minute:'2-digit'}):'—'}</td><td>{a.note||'—'}</td></tr>)}</tbody></table></div>
        </section>
        <section className="panel products-panel"><div className="panel-head"><div><h2>Cuti dan izin</h2><p>Catat pengajuan dan berikan keputusan. Penolakan wajib disertai alasan.</p></div><span className="role-pill">{hrLeaves.filter(x=>x.status==='pending').length} MENUNGGU</span></div>
          <form className="expense-form" onSubmit={addHrLeave}><label>Pegawai<select required value={hrLeaveForm.employee_id} onChange={e=>setHrLeaveForm({...hrLeaveForm,employee_id:e.target.value})}><option value="">Pilih pegawai</option>{hrEmployees.filter(e=>e.employment_status==='active').map(e=><option key={e.id} value={e.id}>{e.employee_code} — {e.full_name}</option>)}</select></label><label>Jenis<select value={hrLeaveForm.leave_type} onChange={e=>setHrLeaveForm({...hrLeaveForm,leave_type:e.target.value as HrLeave['leave_type']})}><option value="annual">Cuti tahunan</option><option value="sick">Sakit</option><option value="permission">Izin</option><option value="unpaid">Cuti tanpa upah</option><option value="other">Lainnya</option></select></label><label>Tanggal mulai<input type="date" required value={hrLeaveForm.start_date} onChange={e=>setHrLeaveForm({...hrLeaveForm,start_date:e.target.value})}/></label><label>Tanggal selesai<input type="date" min={hrLeaveForm.start_date} required value={hrLeaveForm.end_date} onChange={e=>setHrLeaveForm({...hrLeaveForm,end_date:e.target.value})}/></label><label>Alasan<input required value={hrLeaveForm.reason} onChange={e=>setHrLeaveForm({...hrLeaveForm,reason:e.target.value})} placeholder="Alasan pengajuan"/></label><button className="primary-btn" disabled={hrOperationSaving}>Catat pengajuan</button></form>
          <div className="table-wrap"><table><thead><tr><th>PEGAWAI</th><th>JENIS</th><th>PERIODE</th><th>ALASAN</th><th>STATUS</th><th>KEPUTUSAN</th></tr></thead><tbody>{hrLeaves.map(x=><tr key={x.id}><td>{hrEmployees.find(e=>e.id===x.employee_id)?.full_name||'Pegawai'}</td><td>{({annual:'Tahunan',sick:'Sakit',permission:'Izin',unpaid:'Tanpa upah',other:'Lainnya'} as Record<string,string>)[x.leave_type]}</td><td>{x.start_date} — {x.end_date}</td><td>{x.reason}</td><td><span className="status-chip">{({pending:'Menunggu',approved:'Disetujui',rejected:'Ditolak',cancelled:'Dibatalkan'} as Record<string,string>)[x.status]}</span>{x.decision_note&&<small>{x.decision_note}</small>}</td><td>{x.status==='pending'&&<div style={{display:'flex',gap:6}}><button type="button" className="secondary-btn" disabled={hrOperationSaving} onClick={()=>void decideHrRequest('hr_leave_requests',x.id,'approved')}>Setujui</button><button type="button" className="icon-btn danger" disabled={hrOperationSaving} onClick={()=>void decideHrRequest('hr_leave_requests',x.id,'rejected')} title="Tolak">×</button></div>}</td></tr>)}</tbody></table></div>
        </section>
        <section className="panel products-panel"><div className="panel-head"><div><h2>Lembur</h2><p>Catat jam lembur dan proses persetujuannya. Perhitungan upah lembur belum diaktifkan.</p></div><span className="role-pill">{hrOvertime.filter(x=>x.status==='pending').length} MENUNGGU</span></div>
          <form className="expense-form" onSubmit={addHrOvertime}><label>Pegawai<select required value={hrOvertimeForm.employee_id} onChange={e=>setHrOvertimeForm({...hrOvertimeForm,employee_id:e.target.value})}><option value="">Pilih pegawai</option>{hrEmployees.filter(e=>e.employment_status==='active').map(e=><option key={e.id} value={e.id}>{e.employee_code} — {e.full_name}</option>)}</select></label><label>Tanggal<input type="date" required value={hrOvertimeForm.overtime_date} onChange={e=>setHrOvertimeForm({...hrOvertimeForm,overtime_date:e.target.value})}/></label><label>Mulai<input type="time" required value={hrOvertimeForm.start_time} onChange={e=>setHrOvertimeForm({...hrOvertimeForm,start_time:e.target.value})}/></label><label>Selesai<input type="time" required value={hrOvertimeForm.end_time} onChange={e=>setHrOvertimeForm({...hrOvertimeForm,end_time:e.target.value})}/></label><label>Alasan<input required value={hrOvertimeForm.reason} onChange={e=>setHrOvertimeForm({...hrOvertimeForm,reason:e.target.value})} placeholder="Kebutuhan pekerjaan"/></label><button className="primary-btn" disabled={hrOperationSaving}>Catat lembur</button></form>
          <div className="table-wrap"><table><thead><tr><th>PEGAWAI</th><th>TANGGAL</th><th>WAKTU</th><th>DURASI</th><th>ALASAN</th><th>STATUS / AKSI</th></tr></thead><tbody>{hrOvertime.map(x=><tr key={x.id}><td>{hrEmployees.find(e=>e.id===x.employee_id)?.full_name||'Pegawai'}</td><td>{new Date(x.overtime_date+'T00:00:00').toLocaleDateString('id-ID')}</td><td>{new Date(x.start_at).toLocaleTimeString('id-ID',{hour:'2-digit',minute:'2-digit'})} — {new Date(x.end_at).toLocaleTimeString('id-ID',{hour:'2-digit',minute:'2-digit'})}</td><td>{Math.floor(x.minutes/60)}j {x.minutes%60}m</td><td>{x.reason}</td><td><span className="status-chip">{({pending:'Menunggu',approved:'Disetujui',rejected:'Ditolak',cancelled:'Dibatalkan'} as Record<string,string>)[x.status]}</span>{x.status==='pending'&&<div style={{display:'flex',gap:6,marginTop:6}}><button type="button" className="secondary-btn" disabled={hrOperationSaving} onClick={()=>void decideHrRequest('hr_overtime',x.id,'approved')}>Setujui</button><button type="button" className="icon-btn danger" disabled={hrOperationSaving} onClick={()=>void decideHrRequest('hr_overtime',x.id,'rejected')} title="Tolak">×</button></div>}</td></tr>)}</tbody></table></div>
        </section>
      </>}
      {page === 'payroll' && <>
         <section className="panel products-panel"><div className="panel-head"><div><h2>Data kompensasi pegawai</h2><p>Kelola gaji pokok dan tanggal mulai berlakunya. Riwayat kompensasi disimpan terpisah dari data HRD.</p></div></div>
           {payrollEmployees.length===0?<div className="empty-state">Belum ada pegawai yang dapat diproses. Minta HRD menambahkan data pegawai terlebih dahulu.</div>:<form className="expense-form" onSubmit={saveEmployeeCompensation}><label>Pegawai<select required value={compensationForm.employee_id} onChange={e=>setCompensationForm({...compensationForm,employee_id:e.target.value})}><option value="">Pilih pegawai</option>{payrollEmployees.map(e=><option key={e.employee_id} value={e.employee_id}>{e.employee_code} — {e.full_name}</option>)}</select></label><label>Gaji pokok (Rp)<input required type="number" min="0" step="1" value={compensationForm.base_salary} onChange={e=>setCompensationForm({...compensationForm,base_salary:e.target.value})}/></label><label>Berlaku mulai<input required type="date" value={compensationForm.effective_from} onChange={e=>setCompensationForm({...compensationForm,effective_from:e.target.value})}/></label><label>Catatan<input value={compensationForm.notes} onChange={e=>setCompensationForm({...compensationForm,notes:e.target.value})} placeholder="Opsional"/></label><button className="primary-btn" disabled={hrPayrollSaving}>{hrPayrollSaving?'Menyimpan...':'Simpan kompensasi'}</button></form>}
           <div className="panel-head" style={{marginTop:24}}><div><h3>Riwayat kompensasi</h3><p>Catatan perubahan gaji dan masa berlakunya.</p></div></div>
           {compensationHistory.length===0?<div className="empty-state">Belum ada riwayat kompensasi.</div>:<div className="table-wrap"><table><thead><tr><th>Pegawai</th><th>Gaji pokok</th><th>Berlaku mulai</th><th>Berlaku sampai</th><th>Catatan</th></tr></thead><tbody>{compensationHistory.map(item=>{const employee=payrollEmployees.find(row=>row.employee_id===item.employee_id);return <tr key={item.id}><td><b>{employee?.employee_code || 'Pegawai'}</b><small>{employee?.full_name || item.employee_id}</small></td><td>{money(Number(item.base_salary)||0)}</td><td>{new Date(item.effective_from+'T00:00:00').toLocaleDateString('id-ID')}</td><td>{item.effective_to?new Date(item.effective_to+'T00:00:00').toLocaleDateString('id-ID'):'Berjalan'}</td><td>{item.notes || '—'}</td></tr>})}</tbody></table></div>}
         </section>

        <section className="panel products-panel"><div className="panel-head"><div><h2>Periode penggajian</h2><p>Buat periode payroll dan kelola catatan gaji per pegawai. Semua nominal dimasukkan manual; belum ada rumus pajak, BPJS, THR, atau lembur otomatis.</p></div><span className="role-pill">{hrPayrollPeriods.length} PERIODE</span></div>
          <form className="expense-form" onSubmit={createHrPayrollPeriod}><label>Kode periode<input required value={hrPayrollPeriodForm.period_code} onChange={e=>setHrPayrollPeriodForm({...hrPayrollPeriodForm,period_code:e.target.value})} placeholder="2026-12" maxLength={30}/></label><label>Tanggal mulai<input required type="date" value={hrPayrollPeriodForm.period_start} onChange={e=>setHrPayrollPeriodForm({...hrPayrollPeriodForm,period_start:e.target.value})}/></label><label>Tanggal selesai<input required type="date" min={hrPayrollPeriodForm.period_start} value={hrPayrollPeriodForm.period_end} onChange={e=>setHrPayrollPeriodForm({...hrPayrollPeriodForm,period_end:e.target.value})}/></label><label>Catatan<input value={hrPayrollPeriodForm.notes} onChange={e=>setHrPayrollPeriodForm({...hrPayrollPeriodForm,notes:e.target.value})} placeholder="Opsional"/></label><button className="primary-btn" disabled={hrPayrollSaving}>{hrPayrollSaving?'Menyimpan...':'Buat periode draft'}</button></form>
          {hrPayrollPeriods.length===0?<div className="empty-state">Belum ada periode payroll. Buat periode untuk mulai mencatat penggajian.</div>:<div className="table-wrap"><table><thead><tr><th>KODE PERIODE</th><th>RENTANG TANGGAL</th><th>STATUS</th><th>SNAPSHOT</th><th>JURNAL</th><th>CATATAN</th><th>AKSI</th></tr></thead><tbody>{hrPayrollPeriods.map(period=><tr key={period.id}><td><b>{period.period_code}</b></td><td>{new Date(period.period_start+'T00:00:00').toLocaleDateString('id-ID')} — {new Date(period.period_end+'T00:00:00').toLocaleDateString('id-ID')}</td><td><span className="status-chip">{({draft:'Draft',review:'Menunggu persetujuan',approved:'Disetujui',paid:'Dibayar',void:'Dibatalkan'} as Record<string,string>)[period.status]}</span></td><td>{period.reviewed_entry_count ? <><b>{period.reviewed_entry_count} pegawai</b><small>{money(Number(period.reviewed_net_amount)||0)} bersih</small></> : 'Belum dikirim'}</td><td>{period.journal_entry_id?(journalEntries.find(journal=>journal.id===period.journal_entry_id)?.entry_no||'Terposting'):'—'}</td><td>{period.notes||'—'}</td><td><div className="row-actions">{period.status==='draft' && ['owner','admin','finance'].includes(currentRole) && <button className="text-btn" disabled={hrPayrollSaving} onClick={()=>void transitionHrPayrollPeriod(period,'submit')}>Kirim tinjauan</button>}{period.status==='review' && ['owner','admin'].includes(currentRole) && <><button className="text-btn" disabled={hrPayrollSaving || period.reviewed_by===session?.user.id} onClick={()=>void transitionHrPayrollPeriod(period,'approve')}>Setujui</button><button className="text-btn" disabled={hrPayrollSaving} onClick={()=>void transitionHrPayrollPeriod(period,'void')}>Batalkan</button></>}{period.status==='approved' && ['owner','admin'].includes(currentRole) && <button className="text-btn" disabled={hrPayrollSaving || period.approved_by===session?.user.id} onClick={()=>void transitionHrPayrollPeriod(period,'paid')}>Tandai dibayar</button>}{['approved','paid'].includes(period.status) && <button className="text-btn" onClick={()=>exportPayrollCsv(period)}>Unduh CSV</button>}</div></td></tr>)}</tbody></table></div>}
        </section>
        <section className="panel products-panel"><div className="panel-head"><div><h2>Riwayat payroll</h2><p>Jejak pengiriman, persetujuan, pembayaran, dan pembatalan. Riwayat ini hanya dapat dibaca dan tidak dapat diubah dari aplikasi.</p></div><span className="role-pill">{hrPayrollAuditEvents.length} AKTIVITAS</span></div>
          {hrPayrollAuditEvents.length===0?<div className="empty-state">Belum ada aktivitas payroll. Riwayat akan tercatat otomatis saat periode dikirim, disetujui, dibayar, atau dibatalkan.</div>:<div className="table-wrap"><table><thead><tr><th>WAKTU</th><th>PERIODE</th><th>AKTIVITAS</th><th>PELAKU</th><th>RINGKASAN</th></tr></thead><tbody>{hrPayrollAuditEvents.map(event=>{const period=hrPayrollPeriods.find(item=>item.id===event.payroll_period_id);const details=event.details||{};const amount=typeof details.net_amount==='number'?money(details.net_amount):typeof details.reason==='string'?details.reason:'—';const actorName=event.actor_id?actorProfiles[event.actor_id]:null;return <tr key={event.id}><td>{new Date(event.occurred_at).toLocaleString('id-ID')}</td><td><b>{period?.period_code||event.payroll_period_id}</b></td><td><span className="status-chip">{({submitted:'Dikirim untuk ditinjau',approved:'Disetujui',paid:'Dibayar',voided:'Dibatalkan'} as Record<string,string>)[event.event_type]}</span></td><td>{actorName||event.actor_id?.slice(0,8)||'Akun tidak tersedia'}</td><td>{amount}</td></tr>})}</tbody></table></div>}
        </section>
        <section className="panel products-panel"><div className="panel-head"><div><h2>Entri gaji pegawai</h2><p>Nilai bruto, potongan, dan bersih dicatat sebagai snapshot payroll. Satu pegawai hanya boleh memiliki satu entri per periode.</p></div></div>
          {draftPayrollPeriods.length===0?<div className="empty-state">Belum ada periode draft yang dapat diisi. Buat periode baru atau selesaikan proses periode yang sedang berjalan.</div>:payrollEmployees.filter(e=>e.employment_status==='active').length===0?<div className="empty-state">Tambahkan pegawai aktif terlebih dahulu.</div>:<form className="expense-form" onSubmit={addHrPayrollEntry}><label>Periode<select required value={hrPayrollEntryForm.period_id&&draftPayrollPeriods.some(period=>period.id===hrPayrollEntryForm.period_id)?hrPayrollEntryForm.period_id:draftPayrollPeriods[0]?.id||''} onChange={e=>setHrPayrollEntryForm({...hrPayrollEntryForm,period_id:e.target.value})}>{draftPayrollPeriods.map(period=><option key={period.id} value={period.id}>{period.period_code}</option>)}</select></label><label>Pegawai<select required value={hrPayrollEntryForm.employee_id} onChange={e=>{const employee=payrollEmployees.find(item=>item.employee_id===e.target.value);setHrPayrollEntryForm({...hrPayrollEntryForm,employee_id:e.target.value,gross_amount:employee?String(Number(employee.base_salary)||0):''})}}><option value="">Pilih pegawai</option>{payrollEmployees.filter(e=>e.employment_status==='active').map(e=><option key={e.employee_id} value={e.employee_id}>{e.employee_code} — {e.full_name}</option>)}</select></label><label>Bruto (Rp)<input required type="number" min="0" step="1" value={hrPayrollEntryForm.gross_amount} onChange={e=>setHrPayrollEntryForm({...hrPayrollEntryForm,gross_amount:e.target.value})}/></label><label>Potongan (Rp)<input required type="number" min="0" step="1" value={hrPayrollEntryForm.deduction_amount} onChange={e=>setHrPayrollEntryForm({...hrPayrollEntryForm,deduction_amount:e.target.value})}/></label><div className="setting-row"><span>Gaji bersih</span><b>{money(Math.max(0,Number(hrPayrollEntryForm.gross_amount||0)-Number(hrPayrollEntryForm.deduction_amount||0)))}</b></div><button className="primary-btn" disabled={hrPayrollSaving}>{hrPayrollSaving?'Menyimpan...':'Simpan entri draft'}</button></form>}
          <div className="table-wrap"><table><thead><tr><th>PERIODE</th><th>KODE / NAMA PEGAWAI</th><th>GAJI POKOK SNAPSHOT</th><th>BRUTO</th><th>POTONGAN</th><th>BERSIH</th><th>STATUS</th><th>AKSI</th></tr></thead><tbody>{hrPayrollEntries.filter(entry=>entry.payroll_period_id===(draftPayrollPeriods.some(period=>period.id===hrPayrollEntryForm.period_id)?hrPayrollEntryForm.period_id:draftPayrollPeriods[0]?.id||hrPayrollPeriods[0]?.id)).map(entry=>{const period=hrPayrollPeriods.find(item=>item.id===entry.payroll_period_id);const components=hrPayrollItems.filter(item=>item.payroll_entry_id===entry.id);return <tr key={entry.id}><td>{period?.period_code||'Periode'}</td><td><b>{entry.employee_code_snapshot}</b><small>{entry.employee_name_snapshot}</small></td><td>{money(Number(entry.base_salary_snapshot))}</td><td>{money(Number(entry.gross_amount))}</td><td>{money(Number(entry.deduction_amount))}</td><td><b>{money(Number(entry.net_amount))}</b></td><td><span className="status-chip">{entry.calculation_status==='manual_draft'?'Draft manual':entry.calculation_status}</span></td><td><div className="row-actions">{period?.status==='draft'&&<button className="text-btn" onClick={()=>openPayrollComponents(entry)}>Komponen ({components.length})</button>}{period?.status==='paid'&&<button className="text-btn" onClick={()=>printPayrollPayslip(entry,period)}>Slip PDF</button>}</div></td></tr>})}</tbody></table></div>
          {selectedPayrollEntryId&&(()=>{const entry=hrPayrollEntries.find(item=>item.id===selectedPayrollEntryId);if(!entry)return null;const earning=payrollItemDrafts.filter(item=>item.item_type==='earning').reduce((sum,item)=>sum+Number(item.amount||0),0);const deduction=payrollItemDrafts.filter(item=>item.item_type==='deduction').reduce((sum,item)=>sum+Number(item.amount||0),0);return <div className="panel settings-panel"><div className="panel-head"><div><h2>Rincian komponen: {entry.employee_name_snapshot}</h2><p>Jumlah komponen harus sama persis dengan nilai bruto dan potongan pada entri payroll. Perubahan hanya tersedia saat periode masih Draft.</p></div><button type="button" className="text-btn" onClick={()=>setSelectedPayrollEntryId('')}>Tutup</button></div><form className="expense-form" onSubmit={addPayrollComponent}><label>Jenis komponen<select value={payrollItemForm.item_type} onChange={e=>setPayrollItemForm({...payrollItemForm,item_type:e.target.value as 'earning'|'deduction'})}><option value="earning">Penghasilan</option><option value="deduction">Potongan</option></select></label><label>Kode<input required value={payrollItemForm.item_code} onChange={e=>setPayrollItemForm({...payrollItemForm,item_code:e.target.value})} placeholder="BASE / ALLOWANCE / CUT"/></label><label>Nama komponen<input required value={payrollItemForm.item_label} onChange={e=>setPayrollItemForm({...payrollItemForm,item_label:e.target.value})} placeholder="Gaji pokok / Tunjangan / Potongan"/></label><label>Nominal (Rp)<input required type="number" min="1" step="1" value={payrollItemForm.amount} onChange={e=>setPayrollItemForm({...payrollItemForm,amount:e.target.value})}/></label><label>Catatan (opsional)<input value={payrollItemForm.notes} onChange={e=>setPayrollItemForm({...payrollItemForm,notes:e.target.value})}/></label><button className="primary-btn">Tambah komponen</button></form><div className="table-wrap"><table><thead><tr><th>JENIS</th><th>KODE</th><th>KOMPONEN</th><th>NOMINAL</th><th>AKSI</th></tr></thead><tbody>{payrollItemDrafts.map((item,index)=><tr key={index}><td>{item.item_type==='earning'?'Penghasilan':'Potongan'}</td><td>{item.item_code}</td><td>{item.item_label}</td><td>{money(Number(item.amount))}</td><td><button type="button" className="text-btn" onClick={()=>setPayrollItemDrafts(prev=>prev.filter((_,i)=>i!==index))}>Hapus</button></td></tr>)}</tbody></table></div><div className="stats-grid"><article className="stat-card"><span>Total penghasilan komponen</span><strong>{money(earning)}</strong><small>Target: {money(Number(entry.gross_amount))}</small></article><article className="stat-card"><span>Total potongan komponen</span><strong>{money(deduction)}</strong><small>Target: {money(Number(entry.deduction_amount))}</small></article></div><button className="primary-btn" disabled={hrPayrollSaving} onClick={()=>void savePayrollComponents(entry)}>{hrPayrollSaving?'Menyimpan...':'Simpan rincian komponen'}</button></div>})()}
        </section>
      </>}
      {page === 'accounting' && <><section className="panel settings-panel"><div className="panel-head"><div><h2>Ringkasan akuntansi</h2><p>Laporan dibentuk dari jurnal terposting pada workspace aktif. Jurnal draft dan jurnal sumber yang sudah dibalik tidak dihitung.</p></div><span className="role-pill">BUKU BESAR</span></div><div className="stats-grid"><article className="stat-card"><div className="stat-top"><span>Total akun</span><BookOpen/></div><strong>{accounts.length}</strong><small>Daftar akun pada workspace ini</small></article><article className="stat-card"><div className="stat-top"><span>Akun aktif</span><Check/></div><strong>{accounts.filter(account=>account.is_active).length}</strong><small>Akun yang dapat digunakan</small></article><article className="stat-card"><div className="stat-top"><span>Jurnal terbaca</span><ReceiptText/></div><strong>{journalEntries.length}</strong><small>Entri terbaru; laporan memakai seluruh histori terposting</small></article></div><div className="report-date-controls" style={{display:'flex',gap:12,alignItems:'end',flexWrap:'wrap',marginTop:18}}><label>Dari tanggal<input type="date" value={reportStart} max={reportEnd} onChange={e=>setReportStart(e.target.value)}/></label><label>Sampai tanggal<input type="date" value={reportEnd} min={reportStart} max={localDateValue(new Date())} onChange={e=>setReportEnd(e.target.value)}/></label><button className="secondary-btn" onClick={()=>void loadData()}><Activity size={14}/> Segarkan laporan</button></div></section>
      <section className="panel products-panel"><div className="panel-head"><div><h2>Neraca saldo</h2><p>Saldo debit dan kredit kumulatif sampai {new Date(reportEnd+'T00:00:00').toLocaleDateString('id-ID')}.</p></div></div><div className="table-wrap"><table><thead><tr><th>KODE</th><th>NAMA AKUN</th><th>DEBIT</th><th>KREDIT</th></tr></thead><tbody>{accountingBalances.map(row=>{const net=Number(row.closing_debit)-Number(row.closing_credit);return <tr key={row.account_id}><td><b>{row.account_code}</b></td><td>{row.account_name}</td><td>{net>0?money(net):'—'}</td><td>{net<0?money(-net):'—'}</td></tr>})}<tr><th colSpan={2}>TOTAL</th><th>{money(accountingBalances.reduce((sum,row)=>sum+Math.max(0,Number(row.closing_debit)-Number(row.closing_credit)),0))}</th><th>{money(accountingBalances.reduce((sum,row)=>sum+Math.max(0,Number(row.closing_credit)-Number(row.closing_debit)),0))}</th></tr></tbody></table></div></section>
      <section className="panel products-panel"><div className="panel-head"><div><h2>Laporan laba rugi</h2><p>Periode {new Date(reportStart+'T00:00:00').toLocaleDateString('id-ID')} sampai {new Date(reportEnd+'T00:00:00').toLocaleDateString('id-ID')}.</p></div></div>{(()=>{const revenue=accountingBalances.filter(row=>row.account_type==='revenue').reduce((sum,row)=>sum+(row.normal_balance==='credit'?Number(row.period_credit)-Number(row.period_debit):Number(row.period_debit)-Number(row.period_credit)),0);const expense=accountingBalances.filter(row=>row.account_type==='expense').reduce((sum,row)=>sum+(row.normal_balance==='debit'?Number(row.period_debit)-Number(row.period_credit):Number(row.period_credit)-Number(row.period_debit)),0);return <div className="stats-grid"><article className="stat-card"><span>Pendapatan bersih</span><strong>{money(revenue)}</strong></article><article className="stat-card"><span>Total beban</span><strong>{money(expense)}</strong></article><article className="stat-card"><span>Laba / (rugi) periode</span><strong>{money(revenue-expense)}</strong></article></div>})()}<div className="table-wrap"><table><thead><tr><th>AKUN</th><th>PENDAPATAN</th><th>BEBAN</th></tr></thead><tbody>{accountingBalances.filter(row=>row.account_type==='revenue'||row.account_type==='expense').map(row=>{const value=row.account_type==='revenue'?(row.normal_balance==='credit'?Number(row.period_credit)-Number(row.period_debit):Number(row.period_debit)-Number(row.period_credit)):(row.normal_balance==='debit'?Number(row.period_debit)-Number(row.period_credit):Number(row.period_credit)-Number(row.period_debit));return <tr key={row.account_id}><td><b>{row.account_code}</b> — {row.account_name}</td><td>{row.account_type==='revenue'?money(value):'—'}</td><td>{row.account_type==='expense'?money(value):'—'}</td></tr>})}</tbody></table></div></section>
      <section className="panel products-panel"><div className="panel-head"><div><h2>Neraca</h2><p>Posisi saldo sampai {new Date(reportEnd+'T00:00:00').toLocaleDateString('id-ID')}. Laba berjalan ditampilkan terpisah karena belum dilakukan jurnal penutupan periode.</p></div></div>{(()=>{const signed=(row:AccountingBalance)=>row.normal_balance==='debit'?Number(row.closing_debit)-Number(row.closing_credit):Number(row.closing_credit)-Number(row.closing_debit);const assets=accountingBalances.filter(row=>row.account_type==='asset').reduce((sum,row)=>sum+signed(row),0);const liabilities=accountingBalances.filter(row=>row.account_type==='liability').reduce((sum,row)=>sum+signed(row),0);const equity=accountingBalances.filter(row=>row.account_type==='equity').reduce((sum,row)=>sum+signed(row),0);const revenue=accountingBalances.filter(row=>row.account_type==='revenue').reduce((sum,row)=>sum+signed(row),0);const expense=accountingBalances.filter(row=>row.account_type==='expense').reduce((sum,row)=>sum+signed(row),0);return <div className="stats-grid"><article className="stat-card"><span>Total aset</span><strong>{money(assets)}</strong></article><article className="stat-card"><span>Total liabilitas</span><strong>{money(liabilities)}</strong></article><article className="stat-card"><span>Ekuitas tercatat</span><strong>{money(equity)}</strong></article><article className="stat-card"><span>Laba berjalan kumulatif</span><strong>{money(revenue-expense)}</strong></article><article className="stat-card"><span>Liabilitas + ekuitas + laba berjalan</span><strong>{money(liabilities+equity+revenue-expense)}</strong></article></div>})()}</section>
      <section className="panel products-panel"><div className="panel-head"><div><h2>Buku besar per akun</h2><p>Mutasi debit/kredit dan saldo berjalan untuk periode yang dipilih.</p></div></div><label>Pilih akun<select value={selectedLedgerAccountId} onChange={e=>setSelectedLedgerAccountId(e.target.value)}><option value="">Pilih akun</option>{accounts.map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></label>{generalLedgerLoading?<div className="empty-state">Memuat buku besar...</div>:generalLedgerLines.length===0?<div className="empty-state"><ReceiptText size={26}/><b>Belum ada mutasi pada periode ini</b><span>Saldo awal tetap tercermin pada neraca saldo.</span></div>:<div className="table-wrap"><table><thead><tr><th>TANGGAL</th><th>NO. JURNAL</th><th>KETERANGAN</th><th>DEBIT</th><th>KREDIT</th><th>SALDO BERJALAN</th></tr></thead><tbody>{generalLedgerLines.map((line,index)=><tr key={line.entry_no+'-'+index}><td>{new Date(line.entry_date+'T00:00:00').toLocaleDateString('id-ID')}</td><td><b>{line.entry_no}</b></td><td>{line.line_description||line.journal_description}</td><td>{Number(line.debit)>0?money(Number(line.debit)):'—'}</td><td>{Number(line.credit)>0?money(Number(line.credit)):'—'}</td><td>{money(Number(line.running_balance))}</td></tr>)}</tbody></table></div>}</section>
      <section className="panel products-panel">
        <div className="panel-head"><div><h2>Rekonsiliasi bank</h2><p>Cocokkan setiap mutasi rekening koran dengan jurnal pada akun bank. Nilai kredit rekening koran adalah uang masuk dan dipasangkan dengan debit buku besar.</p></div><span className="role-pill">{bankReconciliations.length} REKONSILIASI</span></div>
        <form className="expense-form" onSubmit={createBankReconciliation}>
          <label>Akun bank<select required value={bankReconciliationForm.account_id} onChange={e=>setBankReconciliationForm({...bankReconciliationForm,account_id:e.target.value})}><option value="">Pilih akun bank</option>{accounts.filter(account=>account.is_active&&account.account_type==='asset'&&account.normal_balance==='debit').map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></label>
          <label>Dari tanggal<input required type="date" value={bankReconciliationForm.period_start} max={bankReconciliationForm.period_end} onChange={e=>setBankReconciliationForm({...bankReconciliationForm,period_start:e.target.value})}/></label>
          <label>Sampai tanggal<input required type="date" value={bankReconciliationForm.period_end} min={bankReconciliationForm.period_start} onChange={e=>setBankReconciliationForm({...bankReconciliationForm,period_end:e.target.value})}/></label>
          <label>Saldo awal rekening koran (Rp)<input required type="number" step="0.01" value={bankReconciliationForm.opening_balance} onChange={e=>setBankReconciliationForm({...bankReconciliationForm,opening_balance:e.target.value})}/></label>
          <label>Saldo akhir rekening koran (Rp)<input required type="number" step="0.01" value={bankReconciliationForm.closing_balance} onChange={e=>setBankReconciliationForm({...bankReconciliationForm,closing_balance:e.target.value})}/></label>
          <button className="primary-btn" disabled={bankReconciliationSaving}>{bankReconciliationSaving?'Membuat...':'Buat rekonsiliasi'}</button>
        </form>
        {bankReconciliations.length>0&&<label style={{display:'block',marginTop:18}}>Pilih rekonsiliasi<select value={selectedBankReconciliationId} onChange={e=>{setSelectedBankReconciliationId(e.target.value);setBankCandidateSelection({});setBankSuggestionExpanded({});setBankCsvFile(null);setBankCsvHeaders([]);setBankCsvRecords([])}}>{bankReconciliations.map(item=>{const account=accounts.find(a=>a.id===item.account_id);return <option key={item.id} value={item.id}>{account?.code||'Akun'} · {item.period_start} — {item.period_end} · {item.status==='reconciled'?'Final':'Draft'}</option>})}</select></label>}
        {!selectedBankReconciliation?<div className="empty-state"><Wallet size={26}/><b>Belum ada rekonsiliasi bank</b><span>Buat rekonsiliasi untuk mulai memasukkan mutasi rekening koran.</span></div>:<><div className="stats-grid" style={{marginTop:16}}><article className="stat-card"><span>Saldo awal</span><strong>{money(Number(selectedBankReconciliation.statement_opening_balance))}</strong></article><article className="stat-card"><span>Saldo akhir rekening koran</span><strong>{money(Number(selectedBankReconciliation.statement_closing_balance))}</strong></article><article className="stat-card"><span>Mutasi dicocokkan</span><strong>{bankStatementLines.filter(line=>line.matched_journal_line_id).length}/{bankStatementLines.length}</strong><small>{selectedBankReconciliation.status==='reconciled'?'Rekonsiliasi final':'Belum final'}</small></article></div>
          {selectedBankReconciliation.status==='draft'&&<div className="panel" style={{marginTop:16,padding:16}}>
            <div className="panel-head"><div><h3>Impor mutasi dari CSV</h3><p>Unggah rekening koran, petakan kolom, lalu periksa pratinjau sebelum disimpan.</p></div><span className="role-pill">MAKS. 2.000 BARIS</span></div>
            <label>File rekening koran (.csv)<input type="file" accept=".csv,text/csv" onChange={e=>{const f=e.target.files?.[0];if(f)void readBankCsvFile(f)}}/></label>
            {bankCsvFile&&<><p className="hint">{bankCsvFile.name} · {bankCsvRecords.length} baris data</p>
              <div className="expense-form">{([['date','Tanggal'],['description','Keterangan'],['reference','Referensi (opsional)'],['debit','Debit / uang keluar'],['credit','Kredit / uang masuk']] as Array<[keyof typeof bankCsvMapping,string]>).map(([key,label])=><label key={key}>{label}<select value={bankCsvMapping[key]} onChange={e=>setBankCsvMapping(old=>({...old,[key]:e.target.value}))}><option value="">Pilih kolom</option>{bankCsvHeaders.map(h=><option key={h} value={h}>{h}</option>)}</select></label>)}</div>
              <p className="hint">{bankCsvPreview.length} dari {bankCsvRecords.length} baris valid. Tanggal: YYYY-MM-DD atau DD/MM/YYYY. Nominal mendukung format Indonesia/internasional.</p>
              <div className="table-wrap"><table><thead><tr><th>BARIS</th><th>TANGGAL</th><th>KETERANGAN</th><th>DEBIT</th><th>KREDIT</th><th>VALIDASI</th></tr></thead><tbody>{bankCsvRecords.slice(0,10).map((row,i)=>{const r=bankCsvPreview[i];return <tr key={i}><td>{i+2}</td><td>{r?.transaction_date||'—'}</td><td>{r?.description||'—'}</td><td>{r?money(r.debit):'—'}</td><td>{r?money(r.credit):'—'}</td><td>{r?<span className="stock">Valid</span>:<span className="role-pill">Periksa data</span>}</td></tr>})}</tbody></table></div>
              {bankCsvRecords.length>10&&<p className="hint">Pratinjau 10 baris pertama; semua baris tetap divalidasi.</p>}
              <button type="button" className="primary-btn" disabled={bankCsvSaving||bankCsvPreview.length!==bankCsvRecords.length||!bankCsvPreview.length||!bankCsvMapping.date||!bankCsvMapping.description||!bankCsvMapping.debit||!bankCsvMapping.credit} onClick={()=>void importBankCsv()}>{bankCsvSaving?'Mengimpor...':'Validasi & impor '+bankCsvPreview.length+' mutasi'}</button>
            </>}
          </div>}
          {selectedBankReconciliation.status==='draft'&&<form className="expense-form" onSubmit={addBankStatementLine}><label>Tanggal mutasi<input required type="date" min={selectedBankReconciliation.period_start} max={selectedBankReconciliation.period_end} value={bankStatementForm.transaction_date} onChange={e=>setBankStatementForm({...bankStatementForm,transaction_date:e.target.value})}/></label><label>Keterangan<input required maxLength={240} value={bankStatementForm.description} onChange={e=>setBankStatementForm({...bankStatementForm,description:e.target.value})} placeholder="Contoh: Transfer pelanggan"/></label><label>Referensi<input value={bankStatementForm.reference} onChange={e=>setBankStatementForm({...bankStatementForm,reference:e.target.value})} placeholder="Nomor referensi (opsional)"/></label><label>Debit rekening koran (uang keluar)<input type="number" min="0" step="0.01" value={bankStatementForm.debit} onChange={e=>setBankStatementForm({...bankStatementForm,debit:e.target.value,credit:'0'})}/></label><label>Kredit rekening koran (uang masuk)<input type="number" min="0" step="0.01" value={bankStatementForm.credit} onChange={e=>setBankStatementForm({...bankStatementForm,credit:e.target.value,debit:'0'})}/></label><button className="primary-btn" disabled={bankLineSaving}>{bankLineSaving?'Menyimpan...':'Tambah mutasi rekening koran'}</button></form>}
          {bankStatementLines.length===0?<div className="empty-state">Belum ada mutasi rekening koran untuk dicocokkan.</div>:<div className="table-wrap"><table><thead><tr><th>TANGGAL</th><th>KETERANGAN / REF</th><th>DEBIT BANK</th><th>KREDIT BANK</th><th>REKOMENDASI JURNAL</th><th>STATUS</th></tr></thead><tbody>{bankStatementLines.map(line=>{
            const matchedCandidate=bankReconciliationCandidates.find(candidate=>candidate.journal_line_id===line.matched_journal_line_id)
            const suggestions=getBankMatchSuggestions(line),best=suggestions[0],expanded=!!bankSuggestionExpanded[line.id]
            return <tr key={line.id}>
              <td>{new Date(line.transaction_date+'T00:00:00').toLocaleDateString('id-ID')}</td>
              <td><b>{line.description}</b><small>{line.reference||'—'}</small></td>
              <td>{Number(line.statement_debit)>0?money(Number(line.statement_debit)):'—'}</td>
              <td>{Number(line.statement_credit)>0?money(Number(line.statement_credit)):'—'}</td>
              <td>{line.matched_journal_line_id?<><b>{matchedCandidate?.entry_no||'Jurnal cocok'}</b><small>{matchedCandidate?.description||''}</small></>:<>
                {best?<div className="bank-match-suggestion">
                  <b>{best.candidate.entry_no} · {money(best.candidate.debit||best.candidate.credit)}</b>
                  <small>{best.candidate.entry_date} · Skor {best.score}/100 · {best.reasons.join(' · ')}</small>
                  <div className="row-actions"><button type="button" className="secondary-btn" disabled={selectedBankReconciliation.status!=='draft'||bankLineSaving||best.score<60} onClick={()=>{setBankCandidateSelection(prev=>({...prev,[line.id]:best.candidate.journal_line_id}));setNotice('Kandidat dipilih. Periksa kembali sebelum menekan Cocokkan.')}}>Pilih kandidat</button>
                  {suggestions.length>1&&<button type="button" className="text-btn" onClick={()=>setBankSuggestionExpanded(prev=>({...prev,[line.id]:!prev[line.id]}))}>{expanded?'Sembunyikan':'Lihat '+suggestions.length+' kandidat'}</button>}</div>
                </div>:<small>Tidak ada kandidat dengan nominal dan arah mutasi yang sama.</small>}
                {expanded&&suggestions.slice(1,6).map(item=><div className="bank-match-suggestion" key={item.candidate.journal_line_id}>
                  <b>{item.candidate.entry_no} · {money(item.candidate.debit||item.candidate.credit)}</b>
                  <small>{item.candidate.entry_date} · Skor {item.score}/100 · {item.reasons.join(' · ')}</small>
                  <button type="button" className="text-btn" disabled={selectedBankReconciliation.status!=='draft'||bankLineSaving||item.score<60} onClick={()=>{setBankCandidateSelection(prev=>({...prev,[line.id]:item.candidate.journal_line_id}));setNotice('Kandidat dipilih. Periksa kembali sebelum menekan Cocokkan.')}}>Pilih kandidat ini</button>
                </div>)}
                <label className="bank-match-manual">Pilih manual<select disabled={selectedBankReconciliation.status!=='draft'} value={bankCandidateSelection[line.id]||''} onChange={e=>setBankCandidateSelection(prev=>({...prev,[line.id]:e.target.value}))}><option value="">Pilih jurnal</option>{suggestions.map(item=><option key={item.candidate.journal_line_id} value={item.candidate.journal_line_id}>{item.candidate.entry_date} · {item.candidate.entry_no} · {money(item.candidate.debit||item.candidate.credit)}</option>)}</select></label>
              </>}</td>
              <td>{line.matched_journal_line_id?<span className="stock">Cocok</span>:<span className="role-pill">Belum cocok</span>}{selectedBankReconciliation.status==='draft'&&<div className="row-actions">{line.matched_journal_line_id?<button type="button" className="text-btn" disabled={bankLineSaving} onClick={()=>void unmatchBankStatementLine(line)}>Lepas</button>:<button type="button" className="text-btn" disabled={bankLineSaving||!bankCandidateSelection[line.id]} onClick={()=>void matchBankStatementLine(line)}>Cocokkan</button>}</div>}</td>
            </tr>
          })}</tbody></table></div>}
          {selectedBankReconciliation.status==='draft'?<button className="primary-btn" style={{marginTop:16}} disabled={bankReconciliationSaving||bankStatementLines.length===0||bankStatementLines.some(line=>!line.matched_journal_line_id)} onClick={()=>void finalizeBankReconciliation(selectedBankReconciliation)}>Selesaikan dan kunci rekonsiliasi</button>:<div style={{marginTop:16}}><span className="stock">Final pada {selectedBankReconciliation.reconciled_at?new Date(selectedBankReconciliation.reconciled_at).toLocaleString('id-ID'):'—'}</span><label>Alasan membuka kembali<input value={bankReopenReason} onChange={e=>setBankReopenReason(e.target.value)} minLength={10} placeholder="Minimal 10 karakter"/></label><button className="secondary-btn" disabled={bankReconciliationSaving||bankReopenReason.trim().length<10} onClick={()=>void reopenBankReconciliation(selectedBankReconciliation)}>Buka kembali rekonsiliasi</button></div>}
          <p className="hint">Rekonsiliasi hanya dapat difinalkan jika seluruh mutasi rekening koran dan seluruh jurnal pada akun/periode tersebut sudah cocok, serta saldo awal dan akhir sama persis. Mutasi biaya bank perlu dicatat dahulu sebagai transaksi/jurnal agar dapat dicocokkan.</p>
        </>}
      </section>
      <section className="panel products-panel">
        <div className="panel-head"><div><h2>Periode akuntansi</h2><p>Periode yang ditutup akan mengunci jurnal pada tanggal tersebut. Membuka kembali periode memerlukan alasan dan meninggalkan jejak audit.</p></div><span className="role-pill">{accountingPeriods.filter(period=>period.status==='closed').length} DITUTUP</span></div>
        <form className="expense-form" onSubmit={createAccountingPeriod}><label>Kode periode<input required maxLength={40} value={accountingPeriodForm.period_code} onChange={e=>setAccountingPeriodForm({...accountingPeriodForm,period_code:e.target.value})} placeholder="2026-12"/></label><label>Tanggal mulai<input required type="date" value={accountingPeriodForm.period_start} max={accountingPeriodForm.period_end} onChange={e=>setAccountingPeriodForm({...accountingPeriodForm,period_start:e.target.value})}/></label><label>Tanggal akhir<input required type="date" value={accountingPeriodForm.period_end} min={accountingPeriodForm.period_start} onChange={e=>setAccountingPeriodForm({...accountingPeriodForm,period_end:e.target.value})}/></label><label>Catatan<input value={accountingPeriodForm.notes} onChange={e=>setAccountingPeriodForm({...accountingPeriodForm,notes:e.target.value})} placeholder="Opsional"/></label><button className="primary-btn" disabled={periodSaving}>{periodSaving?'Menyimpan...':'Buat periode'}</button></form>
        {accountingPeriods.length===0?<div className="empty-state">Belum ada periode akuntansi.</div>:<><label style={{display:'block',marginTop:16}}>Alasan tutup / buka kembali periode<input value={periodActionReason} onChange={e=>setPeriodActionReason(e.target.value)} placeholder="Alasan perubahan periode (wajib saat membuka kembali)"/></label><div className="table-wrap"><table><thead><tr><th>PERIODE</th><th>RENTANG TANGGAL</th><th>STATUS</th><th>AKSI</th></tr></thead><tbody>{accountingPeriods.map(period=><tr key={period.id}><td><b>{period.period_code}</b><small>{period.notes||'—'}</small></td><td>{period.period_start} — {period.period_end}</td><td>{period.status==='closed'?<span className="stock">Ditutup</span>:<span className="role-pill">Terbuka</span>}</td><td>{period.status==='open'?<button type="button" className="text-btn" disabled={periodSaving} onClick={()=>void closeAccountingPeriod(period)}>Tutup periode</button>:<button type="button" className="text-btn" disabled={periodSaving||periodActionReason.trim().length<10} onClick={()=>void reopenAccountingPeriod(period)}>Buka kembali</button>}</td></tr>)}</tbody></table></div></>}
        <p className="hint">Penutupan ditolak jika masih ada jurnal Draft, jurnal terposting tidak seimbang, shift kasir terbuka, transaksi aktif tanpa jurnal, atau rekonsiliasi bank Draft yang bertumpang tindih.</p>
      </section>
      <section className="panel products-panel"><div className="panel-head"><div><h2>Daftar akun (Chart of Accounts)</h2><p>Struktur akun standar sebagai dasar laporan keuangan.</p></div><button className="text-btn" onClick={()=>void loadData()}><Activity size={14}/> Segarkan</button></div>{accounts.length===0?<div className="empty-state"><BookOpen size={28}/><b>Daftar akun belum tersedia</b><span>Pastikan migration 018 sudah berhasil dijalankan di Supabase.</span></div>:<div className="table-wrap"><table><thead><tr><th>KODE</th><th>NAMA AKUN</th><th>KELOMPOK</th><th>SALDO NORMAL</th><th>STATUS</th></tr></thead><tbody>{accounts.map(account=><tr key={account.id}><td><b>{account.code}</b></td><td>{account.name}{account.is_system&&<small style={{display:'block',color:'#779080'}}>Akun sistem</small>}</td><td><span className="role-pill">{({asset:'Aset',liability:'Liabilitas',equity:'Ekuitas',revenue:'Pendapatan',expense:'Beban'} as Record<string,string>)[account.account_type]}</span></td><td>{account.normal_balance==='debit'?'Debit':'Kredit'}</td><td><span className="status-chip">{account.is_active?'Aktif':'Nonaktif'}</span></td></tr>)}</tbody></table></div>}</section><section className="panel products-panel"><div className="panel-head"><div><h2>Pemetaan akun pembayaran</h2><p>Atur akun aset untuk penerimaan tunai, QRIS, transfer, dan kartu debit. Perubahan hanya berlaku untuk jurnal transaksi berikutnya.</p></div><span className="role-pill">{paymentAccountMappings.length}/4 METODE</span></div>
          {['owner','admin'].includes(currentRole)&&<form className="expense-form" onSubmit={savePaymentAccountMapping}><label>Metode pembayaran<select value={paymentMappingForm.payment_method} onChange={e=>setPaymentMappingForm({...paymentMappingForm,payment_method:e.target.value as PaymentAccountMapping['payment_method']})}><option value="cash">Tunai</option><option value="qris">QRIS</option><option value="transfer">Transfer</option><option value="debit">Kartu debit</option></select></label><label>Akun aset<select required value={paymentMappingForm.account_id} onChange={e=>setPaymentMappingForm({...paymentMappingForm,account_id:e.target.value})}><option value="">Pilih akun aset</option>{accounts.filter(account=>account.is_active&&account.account_type==='asset').map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></label><button className="primary-btn" disabled={accountMappingSaving||!paymentMappingForm.account_id}>{accountMappingSaving?'Menyimpan...':'Simpan pemetaan'}</button></form>}
          {paymentAccountMappings.length===0?<div className="empty-state">Pemetaan belum tersedia. Pastikan migrasi 023 sudah diterapkan.</div>:<div className="table-wrap"><table><thead><tr><th>METODE</th><th>AKUN ASET</th><th>AKSI</th></tr></thead><tbody>{paymentAccountMappings.map(mapping=><tr key={mapping.id}><td>{{cash:'Tunai',qris:'QRIS',transfer:'Transfer',debit:'Kartu debit'}[mapping.payment_method]}</td><td><select disabled={!['owner','admin'].includes(currentRole)} value={mapping.account_id} onChange={e=>setPaymentAccountMappings(prev=>prev.map(item=>item.id===mapping.id?{...item,account_id:e.target.value}:item))}>{accounts.filter(account=>account.is_active&&account.account_type==='asset').map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></td><td>{['owner','admin'].includes(currentRole)&&<button type="button" className="text-btn" disabled={accountMappingSaving} onClick={()=>void updatePaymentAccountMapping(mapping)}>Simpan</button>}</td></tr>)}</tbody></table></div>}</section>
        <section className="panel products-panel"><div className="panel-head"><div><h2>Pemetaan akun pengeluaran</h2><p>Hubungkan kategori biaya ke akun beban yang sesuai. Kategori tanpa pemetaan tetap memakai akun Beban Operasional standar.</p></div><span className="role-pill">{expenseAccountMappings.length} KATEGORI</span></div>
          {['owner','admin'].includes(currentRole)&&<form className="expense-form" onSubmit={saveExpenseAccountMapping}><label>Kategori pengeluaran<input required maxLength={120} value={expenseMappingForm.category_key} onChange={e=>setExpenseMappingForm({...expenseMappingForm,category_key:e.target.value})} placeholder="Contoh: listrik dan air"/></label><label>Akun beban<select required value={expenseMappingForm.account_id} onChange={e=>setExpenseMappingForm({...expenseMappingForm,account_id:e.target.value})}><option value="">Pilih akun beban</option>{accounts.filter(account=>account.is_active&&account.account_type==='expense').map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></label><button className="primary-btn" disabled={accountMappingSaving||!expenseMappingForm.account_id}>{accountMappingSaving?'Menyimpan...':'Tambah / perbarui'}</button></form>}
          {expenseAccountMappings.length===0?<div className="empty-state">Belum ada kategori khusus. Semua pengeluaran memakai akun Beban Operasional standar.</div>:<div className="table-wrap"><table><thead><tr><th>KATEGORI</th><th>AKUN BEBAN</th><th>AKSI</th></tr></thead><tbody>{expenseAccountMappings.map(mapping=><tr key={mapping.id}><td><b>{mapping.category_key}</b></td><td><select disabled={!['owner','admin'].includes(currentRole)} value={mapping.account_id} onChange={e=>setExpenseAccountMappings(prev=>prev.map(item=>item.id===mapping.id?{...item,account_id:e.target.value}:item))}>{accounts.filter(account=>account.is_active&&account.account_type==='expense').map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></td><td>{['owner','admin'].includes(currentRole)&&<div className="row-actions"><button type="button" className="text-btn" disabled={accountMappingSaving} onClick={()=>{const current=expenseAccountMappings.find(item=>item.id===mapping.id);if(!current||!supabase||!workspace)return;setAccountMappingSaving(true);void supabase.from('accounting_expense_mappings').update({account_id:current.account_id}).eq('workspace_id',workspace.id).eq('id',current.id).then(async({error})=>{if(error)setNotice(error.message);else{await loadData();setNotice('Akun kategori pengeluaran berhasil diperbarui.')}setAccountMappingSaving(false)})}}>Simpan</button><button type="button" className="text-btn" disabled={accountMappingSaving} onClick={()=>void deleteExpenseAccountMapping(mapping)}>Hapus</button></div>}</td></tr>)}</tbody></table></div>}</section>
        <section className="panel products-panel"><div className="panel-head"><div><h2>Pemetaan akun payroll</h2><p>Atur akun buku besar untuk setiap kode komponen. Penghasilan masuk ke akun beban; potongan diarahkan ke aset/piutang atau kewajiban. Komponen yang belum dipetakan akan memblokir pembayaran payroll.</p></div><span className="role-pill">{payrollAccountingMappings.length} PEMETAAN</span></div>
          <form className="workspace-name-form" onSubmit={savePayrollPayableAccount}><label>Akun utang gaji bersih<select required value={payrollAccountingSetting?.payroll_payable_account_id||''} onChange={e=>setPayrollAccountingSetting(prev=>prev?{...prev,payroll_payable_account_id:e.target.value}:{workspace_id:workspace?.id||'',payroll_payable_account_id:e.target.value})}><option value="">Pilih akun kewajiban</option>{accounts.filter(account=>account.is_active&&account.account_type==='liability').map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></label><button className="primary-btn" disabled={payrollAccountingSaving||!payrollAccountingSetting?.payroll_payable_account_id}>{payrollAccountingSaving?'Menyimpan...':'Simpan akun utang gaji'}</button></form>
          <form className="expense-form" onSubmit={savePayrollAccountingMapping}><label>Jenis komponen<select value={payrollAccountingForm.item_type} onChange={e=>setPayrollAccountingForm({...payrollAccountingForm,item_type:e.target.value as 'earning'|'deduction',account_id:''})}><option value="earning">Penghasilan</option><option value="deduction">Potongan</option></select></label><label>Kode komponen<input required maxLength={120} value={payrollAccountingForm.item_code} onChange={e=>setPayrollAccountingForm({...payrollAccountingForm,item_code:e.target.value.toUpperCase()})} placeholder="BASE / ALLOWANCE / LOAN"/></label><label>Akun tujuan<select required value={payrollAccountingForm.account_id} onChange={e=>setPayrollAccountingForm({...payrollAccountingForm,account_id:e.target.value})}><option value="">Pilih akun</option>{accounts.filter(account=>account.is_active&&(payrollAccountingForm.item_type==='earning'?account.account_type==='expense':['asset','liability'].includes(account.account_type))).map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></label><button className="primary-btn" disabled={payrollAccountingSaving}>{payrollAccountingSaving?'Menyimpan...':'Tambah / perbarui pemetaan'}</button></form>
          {payrollAccountingMappings.length===0?<div className="empty-state">Belum ada pemetaan komponen. Payroll tidak dapat ditandai dibayar sampai semua kode komponen memiliki akun.</div>:<div className="table-wrap"><table><thead><tr><th>JENIS</th><th>KODE</th><th>AKUN BUKU BESAR</th><th>AKSI</th></tr></thead><tbody>{payrollAccountingMappings.map(mapping=><tr key={mapping.id}><td>{mapping.item_type==='earning'?'Penghasilan':'Potongan'}</td><td><b>{mapping.item_code}</b></td><td><select value={mapping.account_id} onChange={e=>setPayrollAccountingMappings(prev=>prev.map(item=>item.id===mapping.id?{...item,account_id:e.target.value}:item))}>{accounts.filter(account=>account.is_active&&(mapping.item_type==='earning'?account.account_type==='expense':['asset','liability'].includes(account.account_type))).map(account=><option key={account.id} value={account.id}>{account.code} — {account.name}</option>)}</select></td><td><div className="row-actions"><button type="button" className="text-btn" disabled={payrollAccountingSaving} onClick={()=>void updatePayrollAccountingMapping(mapping)}>Simpan</button><button type="button" className="text-btn" disabled={payrollAccountingSaving} onClick={()=>void deletePayrollAccountingMapping(mapping)}>Hapus</button></div></td></tr>)}</tbody></table></div>}
        </section><section className="panel products-panel"><div className="panel-head"><div><h2>Jurnal umum</h2><p>Tempat pencatatan jurnal dari transaksi usaha.</p></div></div>{journalEntries.length===0?<div className="empty-state"><ReceiptText size={28}/><b>Belum ada jurnal</b><span>Jurnal otomatis dari penjualan, pengeluaran, tiket, dan outbound akan diaktifkan setelah tahap integrasi transaksi berikutnya.</span></div>:<div className="table-wrap"><table><thead><tr><th>TANGGAL</th><th>NOMOR</th><th>KETERANGAN</th><th>SUMBER</th><th>STATUS</th></tr></thead><tbody>{journalEntries.map(entry=><tr key={entry.id}><td>{new Date(entry.entry_date+'T00:00:00').toLocaleDateString('id-ID')}</td><td><b>{entry.entry_no}</b></td><td>{entry.description}</td><td>{entry.source_type||'Manual'}</td><td><span className="status-chip">{entry.status==='posted'?'Terposting':entry.status==='reversed'?'Dibalik':'Draft'}</span></td></tr>)}</tbody></table></div>}</section></>}
      {page === 'settings' && <><section className="panel settings-panel"><div className="panel-head"><div><h2>Identitas bisnis</h2><p>Informasi yang akan tampil pada dashboard dan dokumen usaha.</p></div></div>{currentRole === 'owner' ? <form className="workspace-name-form" onSubmit={saveWorkspaceName}><label>Nama bisnis<input value={workspaceNameDraft || workspace?.name || ''} onChange={e=>{setWorkspaceNameDraft(e.target.value);setWorkspaceMessage('')}} maxLength={100} minLength={2} required/></label><button className="primary-btn" disabled={workspaceSaving || (workspaceNameDraft.trim() || workspace?.name || '') === (workspace?.name || '')}>{workspaceSaving?'Menyimpan...':'Simpan nama bisnis'}</button></form> : <div className="setting-row"><span>Nama bisnis</span><b>{workspace?.name || '-'}</b></div>}<div className="setting-row"><span>Slug workspace</span><b>{workspace?.slug || '-'}</b></div><div className="setting-row"><span>Email akun</span><b>{session.user.email}</b></div><div className="setting-row"><span>Peran akun</span><b>{({owner:"Owner",admin:"Admin",hrd:"HRD",finance:"Finance",cashier:"Kasir",warehouse:"Gudang"} as Record<string,string>)[members.find(member => member.user_id === session.user.id)?.role || ""] || "Tidak diketahui"}</b></div></section><section className="panel settings-panel"><div className="panel-head"><div><h2>Branding & tampilan</h2><p>Atur logo, banner, tagline, dan warna khusus bisnis ini.</p></div></div>{currentRole === 'owner' ? <form className="workspace-name-form" onSubmit={saveBranding}><label>Jenis bisnis<select value={brandingDraft.business_type} onChange={e=>setBrandingDraft({...brandingDraft,business_type:e.target.value})}><option value="general">Umum</option><option value="fnb">F&B / Restoran</option><option value="retail">Retail / Toko</option><option value="tourism">Wisata / Outbound</option><option value="service">Jasa</option></select></label><label>URL logo (HTTPS)<input type="url" value={brandingDraft.logo_url} onChange={e=>setBrandingDraft({...brandingDraft,logo_url:e.target.value})} placeholder="https://.../logo.png"/></label><label>URL banner dashboard (HTTPS)<input type="url" value={brandingDraft.banner_url} onChange={e=>setBrandingDraft({...brandingDraft,banner_url:e.target.value})} placeholder="https://.../banner.jpg"/></label><label>Tagline<input value={brandingDraft.tagline} onChange={e=>setBrandingDraft({...brandingDraft,tagline:e.target.value})} maxLength={120} placeholder="Contoh: Your Happiness is Here"/></label><label>Alamat bisnis<input value={brandingDraft.address} onChange={e=>setBrandingDraft({...brandingDraft,address:e.target.value})} maxLength={240}/></label><label>Nomor kontak<input value={brandingDraft.phone} onChange={e=>setBrandingDraft({...brandingDraft,phone:e.target.value})} maxLength={40}/></label><div className="form-two"><label>Warna utama<input type="color" value={brandingDraft.primary_color} onChange={e=>setBrandingDraft({...brandingDraft,primary_color:e.target.value})}/></label><label>Warna aksen<input type="color" value={brandingDraft.accent_color} onChange={e=>setBrandingDraft({...brandingDraft,accent_color:e.target.value})}/></label></div><button className="primary-btn" disabled={brandingSaving}>{brandingSaving?'Menyimpan...':'Simpan branding bisnis'}</button>{workspaceMessage && <p className={workspaceMessage.includes('berhasil')?'form-success':'form-error'}>{workspaceMessage}</p>}<small className="hint">Pengaturan ini hanya berlaku untuk workspace aktif. Gunakan tautan gambar HTTPS yang dapat diakses publik.</small></form> : <p className="hint">Hanya Owner yang dapat mengubah identitas dan branding bisnis.</p>}</section></>}
      </>}</main><footer className="dash-footer">© 2026 MODUDECK POS <span>Simple tools. Better business.</span></footer></div>
    {receipt && <div className="modal-backdrop" onMouseDown={e => { if (e.target === e.currentTarget) setReceipt(null) }}><section className="receipt-modal"><div className="receipt-mark"><Check size={23}/></div><h2>Transaksi berhasil</h2><p className="receipt-subtitle">Pembayaran telah tersimpan dan stok diperbarui.</p><div className="receipt-paper"><div className="receipt-title">MODUDECK POS</div><div className="receipt-number">{receipt.invoice_no}</div><div className="receipt-rule"/><div><span>Subtotal</span><b>{money(receipt.subtotal)}</b></div><div><span>Diskon</span><b>{money(receipt.discount)}</b></div><div className="receipt-total"><span>TOTAL</span><b>{money(receipt.total)}</b></div><div><span>Pembayaran</span><b>{receipt.payment_method.toUpperCase()}</b></div><div><span>Diterima</span><b>{money(receipt.paid_amount)}</b></div><div><span>Kembalian</span><b>{money(receipt.change_amount)}</b></div><div className="receipt-rule"/><small>Terima kasih telah berbelanja.</small></div><div className="modal-actions"><button className="secondary-btn" onClick={() => setReceipt(null)}>Tutup</button><button className="primary-btn" onClick={() => window.print()}>Cetak struk</button></div></section></div>}
    {modal && <div className="modal-backdrop" onMouseDown={e => { if (e.target === e.currentTarget) setModal(false) }}><section className="product-modal"><div className="modal-head"><div><span className="date-label">{editing ? 'PERBARUI KATALOG' : 'KATALOG TOKO'}</span><h2>{editing ? 'Edit produk' : 'Tambah produk'}</h2></div><button className="icon-btn" onClick={() => setModal(false)}><X size={19}/></button></div><form onSubmit={saveProduct}><label>Nama produk<input required value={productForm.name} onChange={e => setProductForm({...productForm,name:e.target.value})} placeholder="Contoh: Kopi Susu"/></label><label className="product-image-field">Foto produk <small>JPG, PNG, WebP · Maksimal 5 MB</small><input type="file" accept="image/jpeg,image/png,image/webp" onChange={e=>{const file=e.target.files?.[0] || null;setProductImageFile(file);setProductImagePreview(file ? URL.createObjectURL(file) : editing?.image_url || null)}}/>{productImagePreview ? <img className="product-image-preview" src={productImagePreview} alt="Pratinjau foto produk"/> : <span className="product-image-empty"><Package size={23}/>Tambahkan foto produk</span>}</label><div className="form-two"><label>SKU / kode produk<input value={productForm.sku} onChange={e => setProductForm({...productForm,sku:e.target.value})} placeholder="Opsional"/></label><label>Kategori<input value={productForm.category} onChange={e => setProductForm({...productForm,category:e.target.value})} placeholder="Contoh: Minuman"/></label></div><div className="form-two"><label>Harga jual (Rp)<input required type="number" min="0" step="1" value={productForm.price} onChange={e => setProductForm({...productForm,price:e.target.value})} placeholder="0"/></label><label>Harga modal (Rp)<input type="number" min="0" step="1" value={productForm.cost} onChange={e => setProductForm({...productForm,cost:e.target.value})} placeholder="0"/></label></div><label>Stok awal<input type="number" min="0" step="1" value={productForm.stock} onChange={e => setProductForm({...productForm,stock:e.target.value})}/></label>{formError && <div className="form-error"><AlertCircle size={15}/>{formError}</div>}<div className="modal-actions"><button type="button" className="secondary-btn" onClick={() => setModal(false)}>Batal</button><button className="primary-btn" disabled={saving}>{saving ? 'Menyimpan...' : editing ? 'Simpan perubahan' : 'Simpan produk'}</button></div></form></section></div>}
  </main>

  return <main className="shell"><header className="top"><a className="brand" href="/"><span className="mark"><ShoppingBag size={21}/></span>MODUDECK <i>POS</i></a><span className="tag"><b/> SIMPLE POS FOR EVERY BUSINESS</span></header><section className="hero"><div className="intro"><div className="eyebrow"><Zap size={14}/> KASIR PRAKTIS, BISNIS LEBIH TERATUR</div><h1>Jalankan bisnis.<br/><em>Tanpa ribet.</em></h1><p>Kelola penjualan, produk, dan toko dalam satu tempat. Mulai sederhana, berkembang kapan saja.</p><div className="perks"><div><Store/><span><strong>Semua toko dalam satu akun</strong><small>Kelola bisnis dengan lebih mudah</small></span></div><div><BarChart3/><span><strong>Laporan lebih jelas</strong><small>Pantau perkembangan penjualan</small></span></div><div><LockKeyhole/><span><strong>Akses sesuai peran</strong><small>Owner, admin, dan kasir</small></span></div></div><small className="footnote">Dibuat untuk pelaku usaha Indonesia · Harga dalam Rupiah</small></div><div className="auth"><div className="authbrand"><span className="mark"><ShoppingBag size={18}/></span> MODUDECK POS</div><div className="kicker">{mode==='login'?'SELAMAT DATANG KEMBALI':'MULAI LANGKAH PERTAMA'}</div><h2>{mode==='login'?'Masuk ke akun':'Buat akun bisnis'}</h2><p className="sub">{mode==='login'?'Masuk dan lanjutkan mengelola bisnismu.':'Daftarkan akun untuk mulai mengelola tokomu.'}</p><div className="tabs"><button className={mode==='login'?'active':''} onClick={()=>{setMode('login');setNotice('')}}>Masuk</button><button className={mode==='register'?'active':''} onClick={()=>{setMode('register');setNotice('')}}>Daftar</button></div>{!isSupabaseConfigured && <div className="setup"><AlertCircle size={17}/><span>Backend belum dikonfigurasi. Hubungkan project Supabase melalui environment variables sebelum login atau pendaftaran dapat digunakan.</span></div>}<form onSubmit={submit}>{mode==='register'&&<label>Nama pemilik usaha<div className="input"><Store/><input required value={fullName} onChange={e=>setFullName(e.target.value)} placeholder="Nama lengkap" autoComplete="name"/></div></label>}<label>Email<div className="input"><Mail/><input required type="email" value={email} onChange={e=>setEmail(e.target.value)} placeholder="nama@email.com" autoComplete="email"/></div></label>{mode==='register'&&<label>Nama toko<div className="input"><ShoppingBag/><input required value={storeName} onChange={e=>setStoreName(e.target.value)} placeholder="Contoh: Toko Berkah"/></div></label>}<label>Password<div className="input"><LockKeyhole/><input required minLength={8} value={password} onChange={e=>setPassword(e.target.value)} type={show?'text':'password'} placeholder="Minimal 8 karakter"/><button type="button" className="eye" onClick={()=>setShow(!show)} aria-label="Tampilkan password">{show?<EyeOff/>:<Eye/>}</button></div></label>{mode==='login'&&<button type="button" className="forgot" onClick={resetPassword}>Lupa password?</button>}<button className="submit" disabled={!isSupabaseConfigured||busy}>{busy?'Memproses...':mode==='login'?'Masuk ke dashboard':'Buat akun'} <ArrowRight size={17}/></button>{notice&&<p className="notice" role="status">{notice}</p>}</form><div className="secure"><LockKeyhole size={13}/> Akses akun dilindungi Supabase Auth.</div></div><div className="under"><Check size={14}/> Praktis digunakan di HP maupun komputer</div></section><footer><span>© 2026 MODUDECK POS</span><span>Simple tools. Better business.</span></footer></main>
}
