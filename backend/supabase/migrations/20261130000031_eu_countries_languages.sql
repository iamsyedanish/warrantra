-- French- and German-speaking Europe: countries, the euro and the Swiss franc,
-- and each person's app language.
--
-- EUR and CHF both use two minor units, like USD/CAD/GBP, so money_amount
-- (numeric(12,2)) already fits them.

alter domain public.currency_code drop constraint if exists currency_code_check;
alter domain public.currency_code add constraint currency_code_check
  check (value in ('USD', 'CAD', 'GBP', 'EUR', 'CHF'));

alter domain public.country_code drop constraint if exists country_code_check;
alter domain public.country_code add constraint country_code_check
  check (value in ('US', 'CA', 'GB', 'FR', 'DE', 'BE', 'LU', 'CH', 'AT'));

-- The language the app is shown in. Emails and push notifications use it too.
alter table public.profiles
  add column if not exists locale text not null default 'en'
  check (locale in ('en', 'fr', 'de'));

comment on column public.profiles.locale is 'App language (en, fr, de). Used for emails and push notifications.';
