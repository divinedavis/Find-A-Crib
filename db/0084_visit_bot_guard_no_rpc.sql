-- The bot filter's two functions are not for calling from outside (Supabase
-- security check, 2026-12-07: "Function public.visits_bot_guard() can be
-- executed by the anon role as a SECURITY DEFINER function via
-- /rest/v1/rpc/visits_bot_guard").
--
-- Postgres gives every new function EXECUTE to PUBLIC, and Supabase's default
-- privileges add anon, authenticated and service_role by name, so 0083's
-- functions were reachable as RPC endpoints. Calling the trigger function that
-- way only fails ("trigger functions can only be called as triggers"), but
-- visit_bot_reason(ua, ip) answered anyone: a bot's author could ask it which
-- user agents get through.
--
-- A trigger fires without EXECUTE (the privilege is checked when the trigger
-- is created, not when it fires), and visits_bot_guard runs as its owner, so
-- it can still call visit_bot_reason. Nothing else calls either one.

revoke execute on function public.visits_bot_guard() from public, anon, authenticated;
revoke execute on function public.visit_bot_reason(text, text) from public, anon, authenticated;
