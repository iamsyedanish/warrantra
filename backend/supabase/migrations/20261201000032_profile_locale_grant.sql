-- People can change their own app language (profiles UPDATE grants are column-level).
grant update (locale) on public.profiles to authenticated;
