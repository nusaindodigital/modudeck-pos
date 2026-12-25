# MODUDECK POS

Smart Point of Sale & Business Management System.

**Status: Authentication foundation — in development.** The app now contains Supabase Auth login, signup, password-reset flow, and initial workspace lookup UI. It is not yet a complete POS product.

## Stack
- React + TypeScript + Vite
- Supabase Auth and PostgreSQL
- Row Level Security (RLS)
- Lucide icons

## Setup

1. Create a dedicated Supabase project for MODUDECK POS.
2. In Supabase SQL Editor, run `supabase/schema.sql`.
3. Copy `.env.example` to `.env.local`.
4. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` using the project's URL and publishable/anon key.
5. Install and run:
   ```bash
   pnpm install
   pnpm dev
   ```
6. In Supabase Authentication URL Configuration, add the deployed app URL and local URL to allowed redirect URLs.

Never put the Supabase `service_role` key in frontend environment variables or commit real secrets to GitHub.

## Current behavior
- Registration creates a Supabase Auth user.
- A database trigger creates a profile, workspace, and owner membership when signup metadata includes a store name.
- Login uses Supabase Auth.
- Password recovery sends a reset email.
- Workspace visibility is protected by RLS policies.

If email confirmation is enabled, the user must confirm their email before a session is created. The workspace bootstrap trigger runs when the Auth user is created.

## Next milestone
Build tenant-aware product catalog and POS transactions. Add role-safe invitation flow before allowing owners to add staff.
