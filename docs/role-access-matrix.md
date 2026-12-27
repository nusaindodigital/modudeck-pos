# MODUDECK POS — Role Access Matrix

This matrix describes frontend navigation and visibility. PostgreSQL RLS policies and guarded RPC functions remain the security boundary; hiding a menu is not a substitute for database enforcement.

| Module / capability | Owner | Admin | HRD | Finance | Cashier | Warehouse |
|---|---:|---:|---:|---:|---:|---:|
| Dashboard and business-wide summary | Yes | Yes | No | No | No | No |
| Cashier / checkout | Yes | Yes | No | No | Yes | No |
| Product catalog (read) | Yes | Yes | No | No | Yes | Yes |
| Create, edit, delete products | Yes | Yes | No | No | No | No |
| View product cost / margin inputs | Yes | Yes | No | No | No | No |
| User and membership management | Yes | Yes | No | No | No | No |
| Sales and profit reports | Yes | Yes | No | No | No | No |
| Cash shifts and operational expenses | Yes | Yes | No | No | Yes | No |
| Employee identity and HR master data | Yes | Yes | Yes | No | No | No |
| Attendance, leave and overtime | Yes | Yes | Yes | No | No | No |
| Employee compensation history | Yes | Yes | No | Yes | No | No |
| Payroll periods, entries and payroll snapshots | Yes | Yes | No | Yes | No | No |
| Submit payroll for review | Yes | Yes | No | Yes | No | No |
| Approve payroll (not own submission) | Yes | Yes | No | No | No | No |
| Mark approved payroll as paid (not own approval) | Yes | Yes | No | No | No | No |
| Read payroll lifecycle audit | Yes | Yes | No | Yes | No | No |
| Read payroll component breakdown and print paid payslip | Yes | Yes | No | Yes | No | No |
| Manage Draft payroll components (totals must reconcile) | Yes | Yes | No | Yes | No | No |
| Accounting, journal views, general ledger, trial balance, balance sheet, profit and loss, and payroll account mapping | Yes | Yes | No | No | No | No |
| Activity audit | Yes | Yes | No | No | No | No |
| Workspace settings view | Yes | Yes | No | No | No | No |
| Change workspace identity and branding | Yes | No | No | No | No | No |

## Frontend behavior

- HRD is routed to the HRD & Pegawai page only.
- Finance is routed to Payroll only. Payroll employee lookup returns a minimal directory (employee ID, code, name, status, and current base salary); it does not expose employee email, phone, notes, attendance, leave, or overtime.
- HRD can manage employee identity and HR operations, but compensation is stored in a separate table and is not readable by HRD.
- Finance can manage compensation history and prepare/submit payroll. Submitted payroll is frozen; Owner/Admin must approve it, and a different Owner/Admin records payment. Finance cannot read HR attendance, leave, or overtime.
- Payroll lifecycle events (submitted, approved, paid, voided) are stored in a separate append-only audit log visible to Finance/Owner/Admin. The existing general activity audit remains Owner/Admin-only.
- Migration 029 restricts payroll component writes to a Finance-checked SECURITY DEFINER RPC. Component totals must exactly reconcile to the entry gross and deduction amounts; edits are only possible while Draft. HRD cannot read payroll component details.
- Payslips are available only for Paid periods. The browser print view can be saved as PDF; it includes the employee snapshot, period, itemized earnings/deductions, net pay and recorded payment date.
- Migration 030 lets Owner/Admin map each payroll component code to a ledger account. Earnings must map to expense accounts; deductions map to asset/receivable or liability accounts; net salary payable maps to an active liability account. Missing or invalid mappings block payment.
- Marking an approved payroll as Paid creates a balanced, source-linked journal in the same database transaction. A failed or incomplete journal leaves payroll Approved and does not create a partial posting. The action does not initiate a bank transfer.
- Payroll periods can be cancelled only while Draft or Review, with a required reason. Approved/Paid payroll cannot be cancelled or edited through authenticated database privileges.
- Owner and Admin retain access to the existing business modules. Only Owner may assign Admin, HRD, or Finance roles; Admin may assign only Cashier or Warehouse.
- Warehouse lands on Product Catalog; Cashier lands on Cashier.

## Security notes

- This is a UI access matrix, not proof of database authorization.
- Migration 027 moves base salary out of `hr_employees` into `hr_employee_compensation`, applies role-specific RLS, and exposes a Finance-checked minimal payroll directory RPC.
- Migration 028 adds guarded Draft → Review → Approved → Paid transitions, maker-checker separation, review-time totals snapshots, frozen payroll details after submission, and append-only lifecycle audit records. Direct authenticated UPDATE/DELETE privileges on payroll ledger tables are revoked; transitions use narrow SECURITY DEFINER RPCs.
- Migration 029 adds controlled, reconciled earning/deduction components for payslips; authenticated users cannot write directly to the component ledger.
- Migration 030 adds Owner/Admin payroll account mappings, a tenant-scoped payroll journal link, and balanced journal posting as part of the guarded payment transition. Unmapped deduction codes do not default to a guessed liability account.
- Membership role assignment is also guarded in PostgreSQL and validated by the invitation Edge Function.
- Regression tests must verify actual authenticated behavior for every role and cross-workspace isolation before release.
