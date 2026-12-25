# MODUDECK — Lontar Sewu Integrated Management System
## Baseline audit and safe implementation plan

Audit basis: GitHub default branch at the time of review. This document records repository structure and SQL definitions; it does not claim live Supabase database state has been independently inspected.

## Existing application baseline
- Frontend: React 18, TypeScript, Vite 6.
- Backend/data: Supabase Auth and PostgreSQL; browser client uses only VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY.
- Existing UI is concentrated in src/App.tsx.
- Existing pages include dashboard, cashier, products, users, reports, cashier shifts, expenses, and settings.
- Existing SQL files: supabase/schema.sql, 002_products.sql, 003_sales_checkout.sql, 004_shifts_expenses.sql.
- No automated test script or CI workflow was found in the inspected package.json/repository paths.

## Existing POS protections and behaviors
- Workspace membership is checked through RLS and helper functions.
- POS checkout is performed in the create_pos_sale PostgreSQL function.
- Checkout locks product rows, checks stock, inserts sale and sale items, and decrements stock in one database transaction.
- Shift close is performed by close_cash_shift.
- Existing sales table has no shift_id column. Shift close currently aggregates cash sales by workspace and time window, while cash expenses are linked to shift_id. This is a known limitation for multiple registers/cashiers and should be addressed compatibly.
- Existing membership role constraint currently allows owner, admin, cashier, and warehouse. New operational roles must be introduced through a deliberate migration and UI permission mapping, not assumed to exist.

## Non-negotiable compatibility rules
1. Do not rewrite or delete migrations 002, 003, or 004 after they have been applied.
2. Add new, numbered migrations only.
3. Keep old POS records readable; do not backfill fabricated values.
4. Introduce new foreign keys and columns as nullable first where legacy records exist.
5. Keep checkout atomic and stock-safe.
6. Keep service_role secrets on trusted server-side infrastructure only; never in Vite/browser variables.
7. Require RLS policies for every new tenant-owned table.
8. Test existing product, checkout, stock decrement, receipt, shifts, expenses, and reports after each database or UI change.
9. Deploy new modules behind navigation/permission gates until their migrations and tests are complete.
10. Take a database backup before production migrations and keep a rollback/recovery plan.

## Confirmed product decisions
- Ticket sales: online and physical counter.
- Attendance: QR code and GPS verification at clock-in/out; no continuous location tracking.
- Outbound booking: visitor self-service and admin manual entry.
- Payment methods: cash/manual, bank transfer with admin verification, and payment gateway. Midtrans is the first planned gateway, initially in sandbox.

## Target modules
1. Ticketing: ticket types, orders, tickets, QR validation, scan history, counter sales.
2. Booking: outbound packages, visit sessions/capacity, public booking, admin booking, deposits and settlement.
3. Attendance: employee records, QR/GPS check-in/out, schedules, leave and attendance reports.
4. Operations: attractions, guide/instructor assignment, maintenance and daily activity records.
5. Accounting: chart of accounts, journals, ledger, trial balance, financial statements and audit trail.
6. Management dashboard: consolidated operational summaries and unit-level reporting for BUM Desa.

## Recommended delivery sequence
Phase 0: backup, inspect live schema/RLS, establish regression checklist and staging.
Phase 1: roles and permissions foundation.
Phase 2: ticketing and shared payment records; cash counter integration with existing POS.
Phase 3: outbound booking and capacity management.
Phase 4: QR/GPS attendance.
Phase 5: tourism operations.
Phase 6: accounting foundation and BUM Desa unit reports.
Phase 7: integrated management dashboard.

## Payment safety requirements
- Cash/manual payments are recorded by an authorized staff member.
- Bank-transfer proof remains pending until an authorized admin verifies it.
- Gateway payments are confirmed only by a trusted server-side notification after signature and transaction-status verification.
- Ticket issuance and booking payment confirmation must be idempotent.
- Do not expose gateway server keys or webhook secrets to the frontend.
- Keep payment status, order status, and ticket validity as distinct states.

## Phase 0 gate
Before any production migration, verify a recoverable backup and inspect the actual Supabase schema, constraints, indexes, functions, RLS policies, and current data counts. Repository SQL files alone do not prove that production has the same state.
