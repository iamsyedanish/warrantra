-- Accept WebP images (common for e-receipts and screenshots) everywhere JPEG
-- and PNG are accepted. The bytes are still checked: a file is only stored
-- as image/webp when its content really is WebP.

-- 1. The stored type rule on attachments.
do $$
declare c text;
begin
  for c in
    select conname from pg_constraint
     where conrelid = 'public.attachments'::regclass and contype = 'c'
       and pg_get_constraintdef(oid) like '%verified_mime_type%image/heif%'
  loop
    execute format('alter table public.attachments drop constraint %I', c);
  end loop;
end $$;
alter table public.attachments add constraint attachments_verified_mime_type_check
  check (verified_mime_type in ('image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif', 'application/pdf'));

-- 2. The upload starter's declared-type check, edited in place.
do $$
declare
  fn oid;
  def text;
  fixed text;
begin
  select p.oid into fn from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'begin_attachment_upload';
  def := pg_get_functiondef(fn);
  fixed := replace(def, '''image/heif'', ''application/pdf'')', '''image/heif'', ''image/webp'', ''application/pdf'')');
  if fixed = def and position('image/webp' in def) = 0 then
    raise exception 'begin_attachment_upload: type list not found';
  end if;
  execute fixed;
end $$;

-- 3. The storage bucket.
update storage.buckets
   set allowed_mime_types = array_append(allowed_mime_types, 'image/webp')
 where id = 'warranty-files' and not ('image/webp' = any (allowed_mime_types));
