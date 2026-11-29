-- Passkeys removed (owner, 2026-11-29: "We should remove the passkey feature,
-- allow Apple sign in instead"). No real account ever added one (the only
-- rows were the journey's throwaway accounts, deleted by the journey), so
-- nothing is lost. Undoes db/0076_passkeys.sql.
drop function if exists public.passkey_challenge_new(text, text, uuid, integer);
drop function if exists public.passkey_challenge_spend(text);
drop function if exists public.passkey_add(text, uuid, text, integer, bigint, text[], text, integer);
drop function if exists public.passkey_get(text);
drop function if exists public.passkey_used(text, bigint);
drop function if exists public.passkey_list(uuid);
drop function if exists public.passkey_remove(text, uuid);
drop table if exists public.passkey_challenges;
drop table if exists public.passkeys;
