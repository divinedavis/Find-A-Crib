#!/usr/bin/env python3
"""Outside-in uptime check for every product site, every 5 minutes.

error_report.py runs ON the findacrib droplet, so the one failure it can
never report is that droplet going down. This runs on the OTHER droplets:
each box checks every site that is NOT hosted on itself (by comparing the
site's DNS answer with the box's own addresses). Since 2026-10-07 (159 merged
into 104.236) it runs on 104.236 and 167.71: 167 watches what 104.236 hosts,
104.236 watches everything else.

Two failures in a row (~10 min) send one "DOWN" email; the first success
after that sends "back up". State: /var/lib/uptime-watch/state.json.
Each email is also one line in the cron log (/var/log/uptime-watch.log), and
`uptime-watch --status` prints the sites it counts as down right now: the
9 AM morning scan reads both, so an outage is seen even when the email was
archived unread or never arrived.

A site counts as up only when its OWN page answers: a redirect to another
host is a failure, and every site has a line of text its page must contain.
On 2026-12-22 rawchella.com's DNS moved to another company's forwarding
service, which answered every request with a redirect to http://127.0.0.1.
The check followed it into the checking droplet's own nginx, got a 200 from a
different site, and emailed "UP again" while visitors could not reach the
site at all.
SMTP settings come from /etc/uptime-watch.env (SMTP_HOST/PORT/USER/PASSWORD,
ALERT_TO). Deployed by monitoring/deploy_uptime_watch.sh.
"""
from __future__ import annotations

import json
import os
import smtplib
import socket
import ssl
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request
from email.message import EmailMessage
from pathlib import Path

# (url, text the body must contain). Give every site its text: with None any
# 200 passes, a parked-domain page included.
SITES = [
    ("https://findacrib.com/", "Find A Crib"),
    ("https://findacrib.com/api/geo", '"lat"'),
    ("https://creasenyc.com/", "Crease: Laundry"),
    ("https://portal.creasenyc.com/login", "cleaner portal"),
    ("https://api.creasenyc.com/healthz", '"ok":true'),
    # The alias shipped iOS builds and the Stripe webhook still call.
    ("https://crease.divinedavis.com/healthz", '"ok":true'),
    ("https://nemoseamlessgutter.com/", "NEMO Seamless Gutter"),
    ("https://haukley.com/", "Haukley"),
    ("https://rawchella.com/", "Rawchella"),
    ("https://marracat.com/", "Marracat"),
    ("https://caprecruiting.com/", "Collegiate Athletic Planning"),
    ("https://divinedavis.com/", "Divine Davis"),
    ("https://jordansjobfinder.com/", "Job Finder"),
    ("https://workcompapp.com/", "WorkComp+"),
    ("https://hoophouse.104.236.120.144.sslip.io/", "Hoop House"),
    ("https://divinedavis.com/hoophouse/", "Hoop House"),
]
STATE = Path("/var/lib/uptime-watch/state.json")
FAILS_TO_ALERT = 2


def env() -> dict:
    out = {}
    for line in Path("/etc/uptime-watch.env").read_text().splitlines():
        if "=" in line and not line.lstrip().startswith("#"):
            k, v = line.split("=", 1)
            out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def own_ips() -> set[str]:
    return set(subprocess.run(["hostname", "-I"], capture_output=True, text=True).stdout.split())


def same_site(a: str, b: str) -> bool:
    """Two host names are one site when they are equal or differ only by a leading www."""
    return a.lower().removeprefix("www.") == b.lower().removeprefix("www.")


class OffSite(Exception):
    """The site answered with a redirect to another host."""


class StayOnSite(urllib.request.HTTPRedirectHandler):
    """Follow a redirect only within the site being checked (http to https, a
    trailing slash, www to the bare name). Anywhere else is not this site
    answering, whatever the page at the far end says."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        here = urllib.parse.urlsplit(req.full_url).hostname or ""
        there = urllib.parse.urlsplit(newurl).hostname or ""
        if not same_site(here, there):
            raise OffSite(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def check(url: str, needle: str | None) -> str | None:
    """None when healthy, else a one-line reason."""
    req = urllib.request.Request(url, headers={"User-Agent": "uptime-watch/1"})
    t0 = time.time()
    try:
        with urllib.request.build_opener(StayOnSite).open(req, timeout=20) as r:
            body = r.read(400_000).decode("utf-8", "replace")
            if needle and needle not in body:
                return f"HTTP {r.status} but the page is missing {needle!r}"
    except OffSite as e:
        return f"redirects off the site, to {e}"[:200]
    except urllib.error.HTTPError as e:
        return f"HTTP {e.code}"
    except Exception as e:  # timeouts, DNS, TLS, refused
        return f"{type(e).__name__}: {e}"[:200]
    if time.time() - t0 > 15:
        return f"slow: {time.time() - t0:.0f}s"
    return None


def send(cfg: dict, subject: str, body: str) -> None:
    msg = EmailMessage()
    msg["Subject"], msg["From"], msg["To"] = subject, cfg["SMTP_USER"], cfg["ALERT_TO"]
    msg.set_content(body)
    port = int(cfg.get("SMTP_PORT") or 465)
    if port == 465:
        with smtplib.SMTP_SSL(cfg["SMTP_HOST"], port, context=ssl.create_default_context(), timeout=30) as s:
            s.login(cfg["SMTP_USER"], cfg["SMTP_PASSWORD"]); s.send_message(msg)
    else:
        with smtplib.SMTP(cfg["SMTP_HOST"], port, timeout=30) as s:
            s.starttls(context=ssl.create_default_context())
            s.login(cfg["SMTP_USER"], cfg["SMTP_PASSWORD"]); s.send_message(msg)


def stamp() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def watched(mine: set[str]):
    """(url, text, host) for every site this box checks: all but the ones it hosts itself."""
    for url, needle in SITES:
        host = url.split("/")[2]
        try:
            if socket.gethostbyname(host) in mine:
                continue  # can't watch yourself — the other droplet does
        except OSError:
            pass  # DNS failing is exactly what check() should report
        yield url, needle, host


def status() -> None:
    """The sites this box counts as down right now, one line each; nothing when all answer."""
    state = json.loads(STATE.read_text()) if STATE.exists() else {}
    for url, _, _ in watched(own_ips()):
        s = state.get(url) or {}
        if s.get("fails", 0) >= FAILS_TO_ALERT:
            print(f"DOWN now: {url} ({s['fails']} checks in a row) {s.get('last', '')}"[:300])


def main() -> None:
    cfg, mine = env(), own_ips()
    state = json.loads(STATE.read_text()) if STATE.exists() else {}
    box = socket.gethostname()
    for url, needle, host in watched(mine):
        s = state.setdefault(url, {"fails": 0, "alerted": False})
        why = check(url, needle)
        if why is None:
            if s["alerted"]:
                send(cfg, f"UP again: {host}", f"{url} is answering again (checked from {box}).")
                print(f"{stamp()} UP again {host}")
            state[url] = {"fails": 0, "alerted": False}
            continue
        s["fails"] += 1
        s["last"] = why
        if s["fails"] >= FAILS_TO_ALERT and not s["alerted"]:
            send(cfg, f"DOWN: {host}", f"{url} failed {s['fails']} checks in a row, 5 min apart.\n"
                 f"Latest: {why}\nChecked from {box}. You'll get one more email when it's back.")
            print(f"{stamp()} DOWN {host}: {why}")
            s["alerted"] = True
    STATE.parent.mkdir(parents=True, exist_ok=True)
    STATE.write_text(json.dumps(state, indent=1))


if __name__ == "__main__":
    if "--test-email" in os.sys.argv:
        send(env(), "uptime-watch: test", f"Test from {socket.gethostname()} — alerts reach you.")
    elif "--status" in os.sys.argv:
        status()
    else:
        main()
