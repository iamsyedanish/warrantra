-- Live updates in the app: publish the tables people see to Supabase Realtime.
--
-- Realtime checks each table's row-level security for the signed-in user
-- before sending an insert or update, so people only hear about rows they can
-- already read. Delete events carry the primary key only (default replica
-- identity), so nothing else about a deleted row is sent. The app treats every
-- event as "something changed, reload" and never trusts the payload itself.
do $$
declare
  t text;
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    create publication supabase_realtime;
  end if;
  foreach t in array array[
    'items', 'warranties', 'return_windows', 'registrations',
    'claims', 'outcomes',
    'attachments', 'item_attachments',
    'maintenance_tasks', 'service_records',
    'payment_cards',
    'workspace_items', 'workspace_members',
    'capture_drafts',
    'entitlements', 'profiles'
  ] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
