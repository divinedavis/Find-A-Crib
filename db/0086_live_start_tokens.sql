-- Live Activities started from the server (owner, 2026-12-28: "implement all
-- live activities"). The iPhone app (iOS 17.2 or later) gets a push-to-start
-- token for its Live Activity and files it against the signed-in account;
-- saved_alerts.py uses it for one thing only: a re-rental opening at a
-- building that person saved, the same event it already emails them about.
--
-- The owner's rule (2026-12-26: "Only show show homes they saved or on thier
-- own home") is why this table is read by nothing but the saved-building
-- job: there is no way to start a card for an alert match or a promotion.
--
-- A push-to-start token is not the device's APNs token: it is longer, it is
-- per activity type, and it rotates. `env` is the device's claim, as in
-- device_tokens (0030); the sender retries the other host on BadDeviceToken.

create table if not exists public.live_start_tokens (
  token      text primary key,
  user_id    uuid not null references auth.users(id) on delete cascade,
  env        text not null default 'production' check (env in ('production', 'sandbox')),
  lang       text,
  build      text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists live_start_tokens_user_idx on public.live_start_tokens (user_id);

alter table public.live_start_tokens enable row level security;
revoke all on public.live_start_tokens from public, anon, authenticated;
grant select, insert, update, delete on public.live_start_tokens to service_role;

-- Written by findacrib-api's /push/live-start, which has verified the session
-- and passes the account id. One phone has one token at a time, so a new one
-- for the same account and build replaces nothing by itself: the old one
-- answers 410 on its next use and is removed then.
create or replace function public.live_start_token_upsert(p_user_id uuid, p_token text, p_env text, p_lang text, p_build text)
returns void language sql security definer set search_path = public as $$
  insert into public.live_start_tokens (token, user_id, env, lang, build, updated_at)
  values (p_token, p_user_id, coalesce(nullif(p_env, ''), 'production'), nullif(p_lang, ''), p_build, now())
  on conflict (token) do update
    set user_id = excluded.user_id, env = excluded.env, lang = excluded.lang, build = excluded.build, updated_at = now();
$$;

-- Only the caller's own row: the app calls this when Live Activities are
-- switched off in Profile, or on sign-out.
create or replace function public.live_start_token_remove_own(p_token text, p_user_id uuid)
returns void language sql security definer set search_path = public as $$
  delete from public.live_start_tokens where token = p_token and user_id = p_user_id;
$$;

-- The sender's: a token Apple says is gone (410), or one filed under the
-- wrong host.
create or replace function public.live_start_token_remove(p_token text)
returns void language sql security definer set search_path = public as $$
  delete from public.live_start_tokens where token = p_token;
$$;

create or replace function public.live_start_token_refile(p_token text, p_env text)
returns void language sql security definer set search_path = public as $$
  update public.live_start_tokens set env = p_env, updated_at = now()
   where token = p_token and p_env in ('production', 'sandbox');
$$;

-- saved_alerts.py's one lookup per run: the phones of the accounts it is
-- about to tell about a re-rental at a building they saved.
create or replace function public.live_start_tokens_for_users(p_user_ids uuid[])
returns table (user_id uuid, token text, env text, lang text)
language sql security definer set search_path = public as $$
  select t.user_id, t.token, t.env, t.lang
    from public.live_start_tokens t
   where t.user_id = any(coalesce(p_user_ids, '{}'));
$$;

revoke all on function public.live_start_token_upsert(uuid, text, text, text, text) from public, anon, authenticated;
revoke all on function public.live_start_token_remove_own(text, uuid) from public, anon, authenticated;
revoke all on function public.live_start_token_remove(text) from public, anon, authenticated;
revoke all on function public.live_start_token_refile(text, text) from public, anon, authenticated;
revoke all on function public.live_start_tokens_for_users(uuid[]) from public, anon, authenticated;
grant execute on function public.live_start_token_upsert(uuid, text, text, text, text) to service_role;
grant execute on function public.live_start_token_remove_own(text, uuid) to service_role;
grant execute on function public.live_start_token_remove(text) to service_role;
grant execute on function public.live_start_token_refile(text, text) to service_role;
grant execute on function public.live_start_tokens_for_users(uuid[]) to service_role;
