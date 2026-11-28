-- 2026-11-28: the owner asked for a cancellation-rate tile on the dashboard
-- with the industry benchmark in it. dashboard_paying(since) gains the counts
-- behind it, for the people who STARTED Plus in the range (all time when
-- since is null), so the tile follows the range picker like Plus customers:
--
--   cx_started          started Plus in the range
--   cx_decided          their free first month is over: they paid at least
--                       once (paid_since) or the subscription has ended
--   cx_trial_cancelled  ended without ever paying (cancelled in the free month)
--   cx_paid             paid at least once
--   cx_paid_cancelled   paid at least once, then ended
--
-- Someone still in the free month is left out of cx_decided: we cannot know
-- yet whether they cancel. Apple and Stripe do not tell us when a trial turns
-- auto-renew off, so a cancellation shows only once the month runs out.
-- Started from pg_get_functiondef() on production (identical to
-- supabase/migrations/20261013210000_dashboard_plus_customers.sql).
create or replace function public.dashboard_paying(since timestamptz default null)
returns jsonb
language sql stable security definer
set search_path = public
as $$
  with s as (
    select x.*, coalesce(x.current_period_end, case when x.status not in ('active', 'trialing') then x.updated_at end) as ends
      from public.subscriptions x
     where x.plan = 'plus'
       and (x.stripe_subscription_id is not null or x.provider = 'apple')
       and x.user_id not in (select public.dashboard_excluded_ids())
       and x.started_at is not null
  ), live as (
    select * from s where status in ('active', 'trialing') and (ends is null or ends > now())
  ), ended as (
    select * from s where status not in ('active', 'trialing') and (since is null or ends >= since)
  ), paid as (
    select * from live where status = 'active'
    union all
    select * from ended
  ), plus as (
    select * from live
    union all
    select * from ended
  ), cohort as (
    select *, status not in ('active', 'trialing') as gone
      from s where since is null or started_at >= since
  )
  select jsonb_build_object(
    'plus', (select count(*) from plus),
    'plus_new', (select count(*) from plus where since is null or started_at >= since),
    'plus_web', (select count(*) from plus where provider = 'stripe'),
    'plus_app', (select count(*) from plus where provider = 'apple'),
    'paying', (select count(*) from paid),
    'new', (select count(*) from paid where since is null or started_at >= since),
    'ended', (select count(*) from ended),
    'trialing', (select count(*) from live where status = 'trialing'),
    'web', (select count(*) from paid where provider = 'stripe'),
    'app', (select count(*) from paid where provider = 'apple'),
    'paying_now', (select count(*) from live where status = 'active'),
    'cx_started', (select count(*) from cohort),
    'cx_decided', (select count(*) from cohort where paid_since is not null or gone),
    'cx_trial_cancelled', (select count(*) from cohort where paid_since is null and gone),
    'cx_paid', (select count(*) from cohort where paid_since is not null),
    'cx_paid_cancelled', (select count(*) from cohort where paid_since is not null and gone));
$$;
revoke all on function public.dashboard_paying(timestamptz) from public, anon, authenticated;
grant execute on function public.dashboard_paying(timestamptz) to service_role;
