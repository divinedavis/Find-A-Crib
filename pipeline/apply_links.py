"""The application form and document checklist a re-rental links to (owner,
2026-12-01: "Download application doesn't work" — the flyer reader kept the
link's words as How to apply and dropped the link).

links_for(listing, board_marks) reads the listing's page once (plain HTTP,
no browser) and returns up to three {label, url} for anchors that name an
application, a form or a document checklist. On a board (a "#:~:text="
link to one building among several) only the anchors between this
building's text and the next building's count, so a neighbour's form is
never offered. Links are someone else's data: https only, no scripts."""
import html
import re
import urllib.parse
import urllib.request

UA = "Mozilla/5.0 (compatible; FindACrib/1.0; +https://findacrib.com)"
WANT = re.compile(r"\b(application|apply|applying|pre-?application|checklist|required documents?|documents? (list|needed|required)|intake form|rental form)\b", re.I)
NOT = re.compile(r"\b(job|career|employment|privacy|terms|cookie|login|log in|sign in|newsletter)\b", re.I)
MAX = 3


def fetch_html(url, timeout=15):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        if "html" not in (r.headers.get("Content-Type") or "html"):
            return ""
        return r.read(2_000_000).decode("utf-8", "replace")


def fragment(href):
    """The text a "#:~:text=" link points at, lower case, or None."""
    m = re.search(r"#:~:text=([^&]+)", href or "")
    if not m:
        return None
    t = urllib.parse.unquote(m.group(1)).split(",")[0]
    return re.sub(r"\s+", " ", t).strip().lower() or None


def label_of(text, url):
    t = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", text or ""))).strip()
    if re.search(r"checklist|required documents?|documents?", t, re.I):
        return "Document checklist"
    if re.search(r"applica|apply", t, re.I):
        return "Application form" if url.lower().split("?")[0].endswith(".pdf") or re.search(r"download|form|pdf", t, re.I) else "Apply online"
    return t[:40] or "Application"


def links_in(raw, base, start=0, end=None):
    """[{label, url}] for application anchors in raw[start:end]."""
    out, seen = [], set()
    seg = raw[start:end]
    for m in re.finditer(r"""(?is)<a\b[^>]*?\bhref\s*=\s*(["'])(.*?)\1[^>]*>(.*?)</a>""", seg):
        url = urllib.parse.urljoin(base, html.unescape(m.group(2).strip()))
        text = m.group(3)
        words = re.sub(r"<[^>]+>", " ", text) + " " + urllib.parse.unquote(url.rsplit("/", 1)[-1])
        if urllib.parse.urlsplit(url).scheme != "https" or not WANT.search(words) or NOT.search(words):
            continue
        key = url.split("#")[0]
        if key in seen:
            continue
        seen.add(key)
        out.append({"label": label_of(text, url), "url": url[:600]})
        if len(out) >= MAX:
            break
    return out


def links_for(listing, board_marks=None, fetch=fetch_html, shared=False):
    """`board_marks`: the lower-case texts of every listing on the same board
    page, so this one's slice ends where the next building starts. `shared`:
    other listings link this same page with no fragment (Tax Solute's one
    page for nine buildings, three forms): no way to tell whose form is
    whose, so none."""
    href = listing.get("href") or ""
    if not href.startswith("https://") or href.lower().split("?")[0].endswith(".pdf"):
        return []
    mark = fragment(href)
    if shared and not mark:
        return []
    try:
        raw = fetch(href.split("#")[0])
    except Exception:
        return None                      # unknown: try again next time
    if not raw:
        return []
    # The site's own menus name "How to apply" on every page: not this
    # listing's (Reside's header, 2026-12-01).
    raw = re.sub(r"(?is)<(header|nav|footer|script|style|noscript)\b[^>]*>.*?</\1>", " ", raw)
    if not mark:
        return links_in(raw, href)
    low = raw.lower()
    at = low.find(mark)
    if at < 0:
        return []
    nxt = [low.find(m, at + len(mark)) for m in (board_marks or []) if m and m != mark]
    nxt = [i for i in nxt if i > at]
    return links_in(raw, href, at, min(nxt) if nxt else None)
