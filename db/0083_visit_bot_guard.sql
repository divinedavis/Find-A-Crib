-- Bots out of the visitor counts, at the door (owner, 2026-12-03: "remove bots
-- from our dashboard if there are any").
--
-- 11 of the 41 visitors counted on 2026-12-03 were not people (matched minute
-- by minute against the nginx log): a burst of home-page loads from servers in
-- a dozen countries, a "Chrome 158" crawler faking a Google referral, an
-- automated HeadlessChrome, Google's own link scanner opening an alert link in
-- the same second as the reader, a landlord page loaded 8 times in 20 s from 8
-- countries. The page's own isBot() only sees what the bot says about itself.
--
-- visits are written by the browser through PostgREST, which hands the request
-- headers to the database. This trigger drops a browser-sent visit whose
-- user agent names a bot or whose address is in a network no person browses
-- from, and counts what it dropped per day and reason (bot_visit_drops) so the
-- filter can be checked. Rows the API or a job writes (service role) are never
-- touched. No address is stored, only the reason.

create table if not exists public.bot_networks (
  cidr cidr primary key,
  label text not null
);
alter table public.bot_networks enable row level security;
revoke all on public.bot_networks from anon, authenticated;

insert into public.bot_networks (cidr, label) values
  -- Google: link scanners (Gmail, Safe Browsing), the page renderer, crawlers.
  ('66.249.64.0/19', 'google'), ('66.102.0.0/20', 'google'), ('72.14.192.0/18', 'google'),
  ('74.125.0.0/16', 'google'), ('172.253.0.0/16', 'google'), ('209.85.128.0/17', 'google'),
  ('64.233.160.0/19', 'google'), ('108.177.0.0/17', 'google'), ('142.250.0.0/15', 'google'),
  ('216.58.192.0/19', 'google'), ('172.217.0.0/16', 'google')
on conflict (cidr) do nothing;

create table if not exists public.bot_visit_drops (
  day date not null,
  reason text not null,
  n integer not null default 0,
  primary key (day, reason)
);
alter table public.bot_visit_drops enable row level security;
revoke all on public.bot_visit_drops from anon, authenticated;

create or replace function public.visit_bot_reason(ua text, ip text)
returns text language plpgsql stable set search_path = public as $$
declare net text;
begin
  if coalesce(ua, '') = '' then return 'no user agent'; end if;
  if ua ~* '(headless|bot\M|bot/|crawl|spider|slurp|preview|lighthouse|phantom|puppeteer|playwright|selenium|python|curl/|wget|go-http|java/|okhttp|axios|node-fetch|scrapy|httpclient|facebookexternal|verity|proximic|inspectiontool|scanner|internetdata)' then
    return 'user agent';
  end if;
  if ip is not null and ip ~ '^\d{1,3}(\.\d{1,3}){3}$' then
    select label into net from bot_networks where ip::inet << cidr limit 1;
    if net is not null then return 'network: ' || net; end if;
  end if;
  return null;
end $$;

create or replace function public.visits_bot_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare h json; role text; why text;
begin
  role := coalesce(nullif(current_setting('request.jwt.claims', true), '')::json->>'role', '');
  if role not in ('anon', 'authenticated') then return new; end if;
  h := nullif(current_setting('request.headers', true), '')::json;
  if h is null then return new; end if;
  why := visit_bot_reason(h->>'user-agent', coalesce(h->>'cf-connecting-ip', split_part(h->>'x-forwarded-for', ',', 1)));
  if why is null then return new; end if;
  insert into bot_visit_drops (day, reason, n)
    values ((now() at time zone 'America/New_York')::date, why, 1)
    on conflict (day, reason) do update set n = bot_visit_drops.n + 1;
  return null;                                   -- not stored, not counted
end $$;

drop trigger if exists visits_bot_guard on public.visits;
create trigger visits_bot_guard before insert on public.visits
  for each row execute function public.visits_bot_guard();
