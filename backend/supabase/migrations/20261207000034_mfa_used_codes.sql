-- Two-factor: each authenticator code works once. Supabase accepts a code for
-- its whole 30-second window (plus one step either side), so the API records a
-- keyed hash of every accepted code and refuses it a second time for 3 minutes.
create table public.mfa_used_codes (
  user_id    uuid not null references auth.users (id) on delete cascade,
  code_hash  text not null,
  used_at    timestamptz not null default now(),
  primary key (user_id, code_hash)
);
alter table public.mfa_used_codes enable row level security;
revoke all on public.mfa_used_codes from anon, authenticated;
grant all on public.mfa_used_codes to service_role;

-- Every public table carries the two-factor policy (see migration 033).
create policy mfa_required on public.mfa_used_codes as restrictive for all to authenticated
  using ((select app_private.mfa_satisfied())) with check ((select app_private.mfa_satisfied()));
