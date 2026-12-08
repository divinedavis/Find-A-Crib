-- 2026-12-08: email-only alert sign-up from the card over the map.
--
-- Of 2,050 people who found the website in the 30 days before this, 4.5% came
-- back the next day and about 3% signed up for alerts, because the sign-up
-- sat behind an account. The card takes an email address and nothing else.
--
-- That address is typed by someone with no session, so it is UNVERIFIED, and
-- this function is written for exactly that: it can only ADD a row.
--   * An address already on the list is left exactly as it is. Its boroughs
--     and filters are someone's choices, and its unsubscribed_at is their
--     opt-out: lottery_alerts_subscribe() clears that stamp on conflict, which
--     is right for a signed-in owner and would let a stranger switch a
--     person's mail back on here.
--   * It answers ok either way, so it cannot be used to ask who is subscribed.
--   * Unverified sign-ups have their own daily cap, well under the sender's
--     400 an hour, so a script cannot spend the day's welcome emails.
--
-- source: where a subscription came from. null = the account form (every row
-- before this), 'card' = this route. Kept so unverified rows can be counted
-- and, if they are ever abused, found.
alter table public.lottery_alert_subs add column if not exists source text
  check (source is null or length(source) between 1 and 24);

create or replace function public.lottery_alerts_subscribe_new(
  p_email text, p_boroughs text[], p_source text default 'card')
returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare
  v_email text := lower(trim(p_email));
  v_boros text[];
  v_today int;
begin
  select array_agg(distinct b) into v_boros
    from unnest(p_boroughs) b where b = any(array['M','Bk','Q','Bx','SI']);
  if v_boros is null then
    return jsonb_build_object('ok', false, 'reason', 'no_borough');
  end if;
  if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' or length(v_email) > 254 then
    return jsonb_build_object('ok', false, 'reason', 'invalid_email');
  end if;
  select count(*) into v_today from lottery_alert_subs
   where created_at >= current_date and source is not null;
  if v_today >= 300 then
    return jsonb_build_object('ok', false, 'reason', 'signup_cap');
  end if;
  insert into lottery_alert_subs (email, boroughs, kinds, source)
  values (v_email, v_boros, '{lottery,rerental}', coalesce(nullif(left(trim(p_source), 24), ''), 'card'))
  on conflict (email) do nothing;
  return jsonb_build_object('ok', true);
end;
$$;
revoke all on function public.lottery_alerts_subscribe_new(text, text[], text) from public, anon, authenticated;
grant execute on function public.lottery_alerts_subscribe_new(text, text[], text) to service_role;
