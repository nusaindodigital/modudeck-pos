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
| Accounting and journal views | Yes | Yes | No | No | No | No |
| Activity audit | Yes | Yes | No | No | No | No |
| Workspace settings view | Yes | Yes | No | No | No | No |
| Change workspace identity and branding | Yes | No | No | No | No | No |

## Frontend behavior

- HRD is routed to the HRD & Pegawai page only.
- Finance is routed to Payroll only. Payroll employee lookup returns a minimal directory (employee ID, code, name, status, and current base salary); it does not expose employee email, phone, notes, attendance, leave, or overtime.
- HRD can manage employee identity and HR operations, but compensation is stored in a separate table and is not readable by HRD.
- Finance can manage compensation history and payroll, but cannot read HR attendance, leave, or overtime.
- Owner and Admin retain access to the existing business modules. Only Owner may assign Admin, HRD, or Finance roles; Admin may assign only Cashier or Warehouse.
- Warehouse lands on Product Catalog; Cashier lands on Cashier.

## Security notes

- This is a UI access matrix, not proof of database authorization.
- Migration 027 moves base salary out of `hr_employees` into `hr_employee_compensation`, applies role-specific RLS, and exposes a Finance-checked minimal payroll directory RPC.
- Membership role assignment is also guarded in PostgreSQL and validated by the invitation Edge Function.
- Regression tests must verify actual authenticated behavior for every role and cross-workspace isolation before release.
