-- Owner dashboard: dashboard_metrics outgrew PostgREST's 8 s (2026-12-02).
--
-- With events at 647k rows (369k of them ad-tile rows) the function took
-- 5-11 s for every window and the authenticator role's statement_timeout=8s
-- cancelled 3m, 6m and all-time (57014). The dashboard then kept the previous
-- window's numbers under the new window's button. PostgREST applies a
-- function's own statement_timeout to the call (db-hoisted-tx-settings), so
-- this one function gets 30 s and nothing else changes. api_server waits 35 s
-- and serves its last answer for six hours while it refreshes.
alter function public.dashboard_metrics(text, text[]) set statement_timeout = '30s';

-- ios_ev read the whole table for the ~45k app rows (2.1 s of a 6-month
-- call). A partial index on the app's rows lets it skip the rest.
create index concurrently if not exists events_ios_created_idx
  on public.events (created_at) where (props->>'platform') = 'ios';

notify pgrst, 'reload schema';
