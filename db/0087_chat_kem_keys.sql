-- Building chat: quantum-safe wraps (owner, 2026-12-28: "convert existing app
-- to stronger encryption").
--
-- A member's wrap is opened with a key derived from ECDH (Curve25519 on a
-- phone, X25519 in a browser). A quantum computer breaks that, so a chat
-- recorded today could be opened later. A member can now also publish an
-- ML-KEM-768 public key (FIPS 203); a sender who sees one adds an ML-KEM
-- encapsulation to that member's wrap, and the wrap key then needs both
-- secrets (see ChatCrypto in the app and static/chat/chat-crypto.js).
--
-- The column is optional: an older app publishes none and keeps getting the
-- wrap it can open. 1580 characters is base64 of the 1184-byte public key.

alter table public.chat_keys
  add column if not exists kem_key text check (kem_key is null or length(kem_key) = 1580);
alter table public.chat_devices
  add column if not exists kem_key text check (kem_key is null or length(kem_key) = 1580);

-- An ML-KEM key belongs to the identity it was published with. An older build
-- that makes a new identity (a reinstall) writes public_key only; without this
-- the old kem_key would stay, and senders would wrap for a key whose secret
-- that phone no longer has, so it could not read new messages. When the
-- identity key changes and no new ML-KEM key came with it, the old one goes.
create or replace function public.chat_kem_follows_identity() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.public_key is distinct from old.public_key and new.kem_key is not distinct from old.kem_key then
    new.kem_key := null;
  end if;
  return new;
end $$;
revoke execute on function public.chat_kem_follows_identity() from public, anon, authenticated;

drop trigger if exists chat_keys_kem_follows_identity on public.chat_keys;
create trigger chat_keys_kem_follows_identity before update on public.chat_keys
  for each row execute function public.chat_kem_follows_identity();
drop trigger if exists chat_devices_kem_follows_identity on public.chat_devices;
create trigger chat_devices_kem_follows_identity before update on public.chat_devices
  for each row execute function public.chat_kem_follows_identity();
