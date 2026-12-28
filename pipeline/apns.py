#!/usr/bin/env python3
"""Push a borough alert to the iPhone app over APNs.

Used by lottery_alerts.py beside the email: when a subscriber has the app and
has allowed notifications, the same alert lands on the phone the minute it
opens. Standard library only — the dispatcher runs on the droplet's system
python3, which has neither PyJWT nor cryptography — so the provider token is
signed with the openssl binary and the request goes through curl, which
speaks the HTTP/2 APNs requires.

Environment (growth.env on the droplet; never in the repo):
  APNS_KEY_PATH   the team-scoped .p8 (key GNUQ5SMWH6, team CG89RY4W6R — ONE
                  key for every app on the team; Apple issues it once)
  APNS_KEY_ID, APNS_TEAM_ID
  APNS_TOPIC      the bundle id, com.divinedavis.findacrib

The three traps this is built around (memory: apns setup):
  * openssl signs ES256 as DER; Apple wants the raw r||s pair. der_to_jose()
    does that conversion. Get it wrong and APNs answers 403 InvalidProviderToken.
  * The device's "environment" is a CLAIM. A TestFlight build is production,
    a Debug build is sandbox, and a device that misreads its own profile
    registers wrong. On 400 BadDeviceToken we try the other host and, if that
    works, tell the caller to refile the row. Only 410 Unregistered deletes.
  * The provider token is minted at most every 20 minutes and reused for up
    to 50 (Apple rejects faster refreshes); it is cached in a file next to the
    dispatcher state.

    python3 pipeline/apns.py --probe            # credentials check with a fake token
    python3 pipeline/apns.py --to <hex> --env production --title "x" --body "y"
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
if os.path.basename(HERE) == "pipeline":  # in the repo, data and growth/ live one level up; flat copies keep them beside the script
    HERE = os.path.dirname(HERE)
TOKEN_CACHE = os.path.join(HERE, ".apns_token.json")
HOSTS = {"production": "https://api.push.apple.com", "sandbox": "https://api.sandbox.push.apple.com"}


def _b64url(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_jose(der: bytes) -> bytes:
    """ECDSA DER SEQUENCE{INTEGER r, INTEGER s} -> 64 raw bytes r||s."""
    assert der[0] == 0x30, "not a DER sequence"
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    out = b""
    for _ in range(2):
        assert der[i] == 0x02, "expected DER integer"
        n = der[i + 1]
        v = der[i + 2:i + 2 + n]
        out += v.lstrip(b"\x00").rjust(32, b"\x00")
        i += 2 + n
    return out


def provider_token(key_path: str, key_id: str, team_id: str, now: float | None = None) -> str:
    """A signed ES256 JWT, cached for 30 minutes (Apple: refresh no more than
    every 20, no less than every 60)."""
    now = now or time.time()
    try:
        with open(TOKEN_CACHE) as f:
            c = json.load(f)
        if c.get("kid") == key_id and now - c.get("iat", 0) < 30 * 60:
            return c["token"]
    except Exception:
        pass
    header = _b64url(json.dumps({"alg": "ES256", "kid": key_id}).encode())
    claims = _b64url(json.dumps({"iss": team_id, "iat": int(now)}).encode())
    signing = f"{header}.{claims}".encode()
    with tempfile.NamedTemporaryFile(delete=False) as tf:
        tf.write(signing)
        path = tf.name
    try:
        der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path, path],
                             check=True, capture_output=True).stdout
    finally:
        os.unlink(path)
    token = f"{header}.{claims}.{_b64url(der_to_jose(der))}"
    try:
        with open(TOKEN_CACHE, "w") as f:
            json.dump({"kid": key_id, "iat": int(now), "token": token}, f)
        os.chmod(TOKEN_CACHE, 0o600)
    except Exception:
        pass
    return token


def config() -> dict | None:
    c = {k: os.environ.get(k) for k in ("APNS_KEY_PATH", "APNS_KEY_ID", "APNS_TEAM_ID", "APNS_TOPIC")}
    if not all(c.values()) or not os.path.exists(c["APNS_KEY_PATH"]):
        return None
    return c


def _post(host: str, token: str, cfg: dict, payload: dict, collapse: str | None = None, *,
          live: bool = False) -> tuple[int, str]:
    # A Live Activity push has its own type and its own topic: the bundle id
    # plus ".push-type.liveactivity". Sent as an alert it is refused.
    topic = cfg["APNS_TOPIC"] + (".push-type.liveactivity" if live else "")
    cmd = ["curl", "-s", "--http2", "-o", "-", "-w", "\n%{http_code}", "-X", "POST",
           "-H", f"authorization: bearer {provider_token(cfg['APNS_KEY_PATH'], cfg['APNS_KEY_ID'], cfg['APNS_TEAM_ID'])}",
           "-H", f"apns-topic: {topic}", "-H", "apns-push-type: " + ("liveactivity" if live else "alert"),
           "-H", "apns-priority: 10", "-H", "apns-expiration: " + str(int(time.time()) + 6 * 3600),
           "-H", "content-type: application/json"]
    if collapse:
        cmd += ["-H", f"apns-collapse-id: {collapse[:64]}"]
    cmd += ["--data", json.dumps(payload), f"{host}/3/device/{token}"]
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
    body, _, code = (r.stdout or "").rpartition("\n")
    try:
        reason = json.loads(body).get("reason", "") if body.strip() else ""
    except Exception:
        reason = body.strip()[:80]
    return int(code or 0), reason


def send(token: str, env: str, title: str, body: str, url: str | None = None, *,
         collapse: str | None = None, cfg: dict | None = None, extra: dict | None = None) -> dict:
    """Deliver one alert. Returns {ok, status, reason, env, refile, remove}:
    `refile` names the environment that actually worked when the stored one
    did not; `remove` is True only on 410 Unregistered."""
    cfg = cfg or config()
    if not cfg:
        return {"ok": False, "status": 0, "reason": "apns_not_configured", "env": env, "refile": None, "remove": False}
    payload = {"aps": {"alert": {"title": title, "body": body}, "sound": "default"}}
    if url:
        payload["url"] = url
    # Anything else the app reads on tap (the alert's items). APNs caps the
    # whole payload at 4 KB; the caller keeps under that, and this is the
    # backstop — drop extras rather than have Apple reject the push.
    for k, v in (extra or {}).items():
        payload[k] = v
    while len(json.dumps(payload).encode()) > 3900 and isinstance(payload.get("items"), list) and payload["items"]:
        payload["items"].pop()
    env = env if env in HOSTS else "production"
    code, reason = _post(HOSTS[env], token, cfg, payload, collapse)
    refile = None
    if code == 400 and reason == "BadDeviceToken":
        other = "sandbox" if env == "production" else "production"
        code2, reason2 = _post(HOSTS[other], token, cfg, payload, collapse)
        if code2 == 200:
            code, reason, refile, env = code2, reason2, other, other
    return {"ok": code == 200, "status": code, "reason": reason, "env": env,
            "refile": refile, "remove": code == 410}


LIVE_ATTRIBUTES_TYPE = "CribActivityAttributes"   # ios/Shared/CribLive.swift
LIVE_LIFE = 8 * 3600                              # a Live Activity lives eight hours
# Every stored property of CribActivityAttributes but `lang`: Swift's
# decoder wants each one present, a default in the struct does not stand in
# for a missing key, and a card whose attributes do not decode never appears.
LIVE_FIELDS = ("kind", "style", "key", "title", "subtitle", "link", "startEpoch", "endEpoch", "lines", "temps")


def live_start_payload(attributes: dict, title: str, body: str, *, state: dict | None = None,
                       now: float | None = None) -> dict:
    """The push that starts a Live Activity on a phone that is not running
    the app (iOS 17.2+). `attributes` must carry every key in LIVE_FIELDS.
    Apple requires an alert with a start, and shows it as the notification."""
    missing = [k for k in LIVE_FIELDS if k not in attributes]
    if missing:
        raise ValueError("live activity attributes missing: " + ", ".join(missing))
    now = now or time.time()
    return {"aps": {"timestamp": int(now), "event": "start",
                    "content-state": state or {"step": 1},
                    "attributes-type": LIVE_ATTRIBUTES_TYPE,
                    "attributes": attributes,
                    "stale-date": int(attributes["endEpoch"]),
                    "alert": {"title": title, "body": body}}}


def send_live_start(token: str, env: str, attributes: dict, title: str, body: str, *,
                    cfg: dict | None = None) -> dict:
    """Start one Live Activity. Same answer shape as send(): `refile` names
    the host that worked when the stored one did not, `remove` is True only
    on 410."""
    cfg = cfg or config()
    if not cfg:
        return {"ok": False, "status": 0, "reason": "apns_not_configured", "env": env, "refile": None, "remove": False}
    payload = live_start_payload(attributes, title, body)
    if len(json.dumps(payload).encode()) > 3900:
        return {"ok": False, "status": 0, "reason": "payload_too_large", "env": env, "refile": None, "remove": False}
    env = env if env in HOSTS else "production"
    code, reason = _post(HOSTS[env], token, cfg, payload, live=True)
    refile = None
    if code == 400 and reason == "BadDeviceToken":
        other = "sandbox" if env == "production" else "production"
        code2, reason2 = _post(HOSTS[other], token, cfg, payload, live=True)
        if code2 == 200:
            code, reason, refile, env = code2, reason2, other, other
    return {"ok": code == 200, "status": code, "reason": reason, "env": env,
            "refile": refile, "remove": code == 410}


def probe(cfg: dict) -> int:
    """Credentials check without a device: a fake but well-formed token must
    come back 400 BadDeviceToken from BOTH hosts. 403 means the key, key id,
    team id or the DER->JOSE conversion is wrong."""
    fake = "ab" * 32
    ok = True
    for env, host in HOSTS.items():
        code, reason = _post(host, fake, cfg, {"aps": {"alert": "probe"}})
        good = code == 400 and reason == "BadDeviceToken"
        ok &= good
        print(f"{env:11s} {code} {reason:22s} {'credentials OK' if good else 'PROBLEM'}")
        # The Live Activity topic, with a well-formed start: the same answer
        # means the key may use that topic too.
        demo = {"kind": "rerental", "style": 0, "key": "0", "title": "probe", "subtitle": "", "link": "findacrib://search",
                "startEpoch": time.time(), "endEpoch": time.time() + LIVE_LIFE, "lines": [], "temps": []}
        code, reason = _post(host, fake * 2, cfg, live_start_payload(demo, "probe", "probe"), live=True)
        good = code == 400 and reason == "BadDeviceToken"
        ok &= good
        print(f"{env:11s} {code} {reason:22s} {'live activity topic OK' if good else 'PROBLEM (live activity)'}")
    return 0 if ok else 1


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--probe", action="store_true")
    ap.add_argument("--to", help="device token (64 hex)")
    ap.add_argument("--to-email", help="every phone registered to this account (needs SUPABASE_SERVICE_KEY)")
    ap.add_argument("--env", default="production")
    ap.add_argument("--title", default="Find A Crib")
    ap.add_argument("--body", default="Test alert")
    ap.add_argument("--url")
    a = ap.parse_args()
    cfg = config()
    if not cfg:
        sys.exit("APNS_KEY_PATH / APNS_KEY_ID / APNS_TEAM_ID / APNS_TOPIC not set, or the key file is missing")
    if a.probe:
        return probe(cfg)
    if a.to_email:
        # The dispatcher's own lookup, so a test goes exactly where a real
        # alert would.
        key = os.environ.get("SUPABASE_SERVICE_KEY") or os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
        url = os.environ.get("SUPABASE_URL", "https://dbaifotzwlxjvsxjohjt.supabase.co")
        if not key:
            sys.exit("SUPABASE_SERVICE_KEY not set (growth.env)")
        import urllib.request
        req = urllib.request.Request(f"{url}/rest/v1/rpc/device_tokens_for_emails",
                                     data=json.dumps({"p_emails": [a.to_email]}).encode(),
                                     headers={"apikey": key, "Authorization": f"Bearer {key}",
                                              "Content-Type": "application/json"}, method="POST")
        with urllib.request.urlopen(req, timeout=20) as r:
            devices = json.loads(r.read() or b"[]")
        if not devices:
            sys.exit(f"no phone registered for {a.to_email} — install the app, sign in, turn alerts on")
        for d in devices:
            r = send(d["token"], d.get("env") or "production", a.title, a.body, a.url, cfg=cfg)
            print(d["token"][:8] + "…", json.dumps(r))
        return 0
    if not a.to:
        sys.exit("--to <device token hex>, --to-email <address> or --probe")
    print(json.dumps(send(a.to, a.env, a.title, a.body, a.url, cfg=cfg)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
