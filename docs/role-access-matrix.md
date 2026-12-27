# MODUDECK POS — Role Access Matrix

This matrix describes frontend navigation and visibility. PostgreSQL RLS policies and RPC authorization remain the security boundary; hiding a menu is not a substitute for database enforcement.

| Module / capability | Owner | Admin | Cashier | Warehouse |
|---|---:|---:|---:|---:|
| Dashboard and business-wide summary | Yes | Yes | No | No |
| Cashier / checkout | Yes | Yes | Yes | No |
| Product catalog (read) | Yes | Yes | Yes | Yes |
| Create, edit, delete products | Yes | Yes | No | No |
| View product cost / margin inputs | Yes | Yes | No | No |
| User and membership management | Yes | Yes | No | No |
| Sales and profit reports | Yes | Yes | No | No |
| Cash shifts | Yes | Yes | Yes | No |
| Record and review expenses | Yes | Yes | Yes | No |
| Accounting and journal views | Yes | Yes | No | No |
| HR employee, attendance, leave and overtime management | Yes | Yes | No | No |
| Payroll periods, salary snapshots and payroll entries | Yes | Yes | No | No |
| Activity audit | Yes | Yes | No | No |
| Workspace settings view | Yes | Yes | No | No |
| Change workspace identity and branding | Yes | No | No | No |

## Frontend behavior

- Navigation only lists modules available to the active workspace role.
- Direct attempts to open an unavailable page are redirected to the role's operational landing page.
- Warehouse lands on Product Catalog; Cashier lands on Cashier.
- Product mutation controls and product cost values are hidden from Cashier and Warehouse.
- Admin may view workspace settings, but only Owner can change workspace identity or branding.

## Security notes

- This is a user-interface access matrix, not proof of database authorization.
- Continue enforcing each write and read permission in RLS policies and guarded RPC functions.
- Any change to this matrix must be checked against Supabase migrations and role-boundary regression tests before release.
