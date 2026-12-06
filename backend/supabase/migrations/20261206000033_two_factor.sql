-- Two-factor authentication (authenticator app + one-time backup codes).
--
-- Supabase Auth holds the authenticator (TOTP) factors and issues aal2 sessions
-- after a correct code. This migration adds:
--   * backup codes (only keyed hashes are stored; each works once),
--   * a persistent lockout counter for wrong codes,
--   * enforcement in the database: once a person has a verified factor, an aal1
--     session (password or Google only, no code yet) can read or change nothing.
--     Tables and storage get a RESTRICTIVE policy; PostgREST requests (tables and
--     RPCs, including SECURITY DEFINER ones) are checked before they run.
-- The API checks the same thing first (middleware requireMfa).

create table public.mfa_backup_codes (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  code_hash   text not null,
  used_at     timestamptz,
  created_at  timestamptz not null default now()
);
create index mfa_backup_codes_user_unused on public.mfa_backup_codes (user_id) where used_at is null;
alter table public.mfa_backup_codes enable row level security;
-- No policies: only the server (service role) reads or writes these.
revoke all on public.mfa_backup_codes from anon, authenticated;
grant all on public.mfa_backup_codes to service_role;

create table public.mfa_attempts (
  user_id       uuid primary key references auth.users (id) on delete cascade,
  failures      integer not null default 0,
  locked_until  timestamptz,
  updated_at    timestamptz not null default now()
);
alter table public.mfa_attempts enable row level security;
revoke all on public.mfa_attempts from anon, authenticated;
grant all on public.mfa_attempts to service_role;

-- True when this request may touch personal data: the session passed the code
-- step (aal2), or the person has no verified second factor.
create or replace function app_private.mfa_satisfied()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
      or auth.uid() is null
      or not exists (
        select 1 from auth.mfa_factors f
        where f.user_id = auth.uid() and f.status::text = 'verified'
      );
$$;
revoke all on function app_private.mfa_satisfied() from public;
grant execute on function app_private.mfa_satisfied() to anon, authenticated, service_role;

-- Every public table with row-level security, and storage objects.
do $$
declare r record;
begin
  for r in select schemaname, tablename from pg_tables where schemaname = 'public' and rowsecurity loop
    execute format(
      'create policy mfa_required on %I.%I as restrictive for all to authenticated using ((select app_private.mfa_satisfied())) with check ((select app_private.mfa_satisfied()))',
      r.schemaname, r.tablename);
  end loop;
end $$;

create policy mfa_required on storage.objects as restrictive for all to authenticated
  using ((select app_private.mfa_satisfied())) with check ((select app_private.mfa_satisfied()));

-- PostgREST runs this before every request (tables and RPCs).
create or replace function app_private.check_request()
returns void
language plpgsql
stable
set search_path = ''
as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') = 'authenticated' and not app_private.mfa_satisfied() then
    raise exception 'mfa_required'
      using errcode = '42501', hint = 'Enter the code from your authenticator app to continue.';
  end if;
end;
$$;
-- PostgREST calls it as the request role, anonymous visitors included.
grant usage on schema app_private to anon;
revoke all on function app_private.check_request() from public;
grant execute on function app_private.check_request() to anon, authenticated, service_role;

do $$
begin
  if exists (select 1 from pg_roles where rolname = 'authenticator') then
    execute 'alter role authenticator set pgrst.db_pre_request = ''app_private.check_request''';
    notify pgrst, 'reload config';
  end if;
end $$;

-- Fast check for the API (service role only): does this person have 2FA on?
create or replace function public.mfa_enabled(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from auth.mfa_factors f
    where f.user_id = p_user_id and f.status::text = 'verified'
  );
$$;
revoke all on function public.mfa_enabled(uuid) from public, anon, authenticated;
grant execute on function public.mfa_enabled(uuid) to service_role;
