-- Recall alerts: public safety recalls (US CPSC, EU Safety Gate) matched
-- against the things people own.
--
-- product_recalls is public information, copied in by the worker; anyone
-- signed in may read it. recall_matches links one person's item to one
-- recall; they decide whether it is theirs.

create table public.product_recalls (
  id             uuid primary key default gen_random_uuid(),
  source         text not null check (source in ('cpsc', 'eu_safety_gate')),
  source_ref     text not null check (char_length(source_ref) <= 120),
  region         text not null check (region in ('US', 'EU')),
  published_on   date not null,
  title          text not null check (char_length(title) <= 500),
  brand          text check (char_length(brand) <= 200),
  -- Lower-case letters and digits only, so "Bosch GmbH" and "BOSCH" compare equal.
  brand_key      text check (char_length(brand_key) <= 200),
  product_name   text check (char_length(product_name) <= 500),
  product_type   text check (char_length(product_type) <= 200),
  models         text[] not null default '{}',
  model_keys     text[] not null default '{}',
  barcodes       text[] not null default '{}',
  -- Every word key a brand could match on: the maker, plus single and paired
  -- words of the title and product name ("black decker" -> "blackdecker").
  search_keys    text[] not null default '{}',
  hazard         text check (char_length(hazard) <= 4000),
  remedy         text check (char_length(remedy) <= 4000),
  risk_level     text check (char_length(risk_level) <= 120),
  url            text check (char_length(url) <= 2048),
  image_url      text check (char_length(image_url) <= 2048),
  created_at     timestamptz not null default now(),
  unique (source, source_ref)
);
create index product_recalls_brand_idx on public.product_recalls (brand_key);
create index product_recalls_models_idx on public.product_recalls using gin (model_keys);
create index product_recalls_barcodes_idx on public.product_recalls using gin (barcodes);
create index product_recalls_search_idx on public.product_recalls using gin (search_keys);
create index product_recalls_published_idx on public.product_recalls (published_on desc);

alter table public.product_recalls enable row level security;
revoke all on public.product_recalls from anon, authenticated;
grant select on public.product_recalls to authenticated;
grant all on public.product_recalls to service_role;
create policy product_recalls_read on public.product_recalls for select to authenticated using (true);
create policy mfa_required on public.product_recalls as restrictive for all to authenticated
  using ((select app_private.mfa_satisfied())) with check ((select app_private.mfa_satisfied()));

create table public.recall_matches (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references public.profiles (id) on delete cascade,
  item_id      uuid not null references public.items (id) on delete cascade,
  recall_id    uuid not null references public.product_recalls (id) on delete cascade,
  -- model: the model number or barcode matches (likely); name: brand and product name only (possible).
  strength     text not null check (strength in ('model', 'name')),
  state        text not null default 'open' check (state in ('open', 'mine', 'not_mine', 'resolved')),
  notified_at  timestamptz,
  decided_at   timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  unique (item_id, recall_id)
);
create index recall_matches_user_idx on public.recall_matches (user_id, state);
create trigger recall_matches_updated_at before update on public.recall_matches
  for each row execute function app_private.set_updated_at();

alter table public.recall_matches enable row level security;
revoke all on public.recall_matches from anon, authenticated;
grant select on public.recall_matches to authenticated;
grant update (state, decided_at) on public.recall_matches to authenticated;
grant all on public.recall_matches to service_role;
create policy recall_matches_own_read on public.recall_matches for select to authenticated
  using (user_id = (select auth.uid()));
create policy recall_matches_own_update on public.recall_matches for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy mfa_required on public.recall_matches as restrictive for all to authenticated
  using ((select app_private.mfa_satisfied())) with check ((select app_private.mfa_satisfied()));

-- Where each source's sync got to.
create table public.recall_sync_state (
  -- 'items' tracks which edited items were last checked against the recalls.
  source          text primary key check (source in ('cpsc', 'eu_safety_gate', 'items')),
  last_synced_at  timestamptz,
  cursor          text,
  updated_at      timestamptz not null default now()
);
alter table public.recall_sync_state enable row level security;
revoke all on public.recall_sync_state from anon, authenticated;
grant all on public.recall_sync_state to service_role;
create policy mfa_required on public.recall_sync_state as restrictive for all to authenticated
  using ((select app_private.mfa_satisfied())) with check ((select app_private.mfa_satisfied()));

-- Items compare by a brand key: lower case, company forms (GmbH, Inc…) dropped,
-- then letters and digits only. recall.service.ts brandKey() does the same.
alter table public.items add column brand_key text generated always as (
  nullif(regexp_replace(
    regexp_replace(lower(coalesce(brand, '')), '\m(gmbh|inc|llc|ltd|co|corp|corporation|company|ag|se|sa|srl|bv|plc|limited|kg)\M', ' ', 'g'),
    '[^a-z0-9]', '', 'g'), '')) stored;
create index items_brand_key_idx on public.items (brand_key) where brand_key is not null;
create index items_updated_idx on public.items (updated_at);

-- Recall alerts are on unless switched off (existing accounts included).
alter table public.profiles alter column notification_preferences set default jsonb_build_object(
  'warranty',     jsonb_build_object('enabled', true, 'offsets_days', jsonb_build_array(30, 7, 1)),
  'return',       jsonb_build_object('enabled', true, 'offsets_days', jsonb_build_array(7, 3, 1)),
  'registration', jsonb_build_object('enabled', true, 'offsets_days', jsonb_build_array(7, 1)),
  'claim_follow_up', jsonb_build_object('enabled', true, 'offsets_days', jsonb_build_array(0)),
  'maintenance',  jsonb_build_object('enabled', true, 'offsets_days', jsonb_build_array(3, 0)),
  'monthly_digest', jsonb_build_object('enabled', false),
  'recall',       jsonb_build_object('enabled', true)
);
