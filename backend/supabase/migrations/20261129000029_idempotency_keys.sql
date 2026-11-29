-- Replay-safe adds: the first successful answer to a request with an
-- Idempotency-Key is kept so a resend (a change made offline whose reply was
-- lost) returns the same result instead of saving a second copy.
-- Server-only: row-level security on with no policies, so only the service
-- role reads or writes it. Rows older than 7 days are cleared by the worker.
create table if not exists public.idempotency_keys (
  user_id    uuid not null references auth.users(id) on delete cascade,
  key        text not null check (char_length(key) between 8 and 128),
  method     text not null,
  path       text not null,
  status     integer not null,
  response   jsonb,
  created_at timestamptz not null default now(),
  primary key (user_id, key)
);

create index if not exists idempotency_keys_created_idx on public.idempotency_keys (created_at);

alter table public.idempotency_keys enable row level security;
revoke all on public.idempotency_keys from anon, authenticated;
