"""error_report.js_errors — stackless ad-stack rejections are browser noise."""
import error_report as E


def row(msg, kind="promise", at="", name=None):
    return {"event": "js_error", "props": {"msg": msg, "kind": kind, "at": at, **({"name": name} if name else {})},
            "visitor_id": "v1", "path": "/", "created_at": "2026-10-05T01:26:45Z"}


def test_stackless_timeout_and_unavailable_are_noise():
    js = E.js_errors([row("operation timed out"), row("UnavailableError"),
                      row("Cannot destructure property 'data' from null or undefined value"),
                      row("Cannot destructure property 'body' from null or undefined value"),
                      row("Message Timeout", name="Error")])
    assert all(v["noise"] for v in js.values())


def test_the_same_words_with_our_stack_are_not():
    js = E.js_errors([row("operation timed out", at="https://findacrib.com/:5123"),
                      row("Message Timeout", at="https://findacrib.com/:5123"),
                      row("Cannot destructure property 'body' from null or undefined value",
                          at="https://findacrib.com/:5123")])
    assert not any(v["noise"] for v in js.values())


def test_a_rejection_with_no_reason_is_noise():
    js = E.js_errors([row("", name="undefined")])
    assert all(v["noise"] for v in js.values())


def test_an_empty_error_with_a_name_or_our_stack_is_not():
    js = E.js_errors([row("", name="TypeError"), row("", name="undefined", at="https://findacrib.com/:812")])
    assert not any(v["noise"] for v in js.values())


def test_a_safari_extension_error_is_noise():
    js = E.js_errors([row("_0x43b06e is not an Object. (evaluating '_0x1617de in _0x43b06e')",
                          at="IhDtT@webkit-masked-url://hidden/:14816:55")])
    assert all(v["noise"] for v in js.values())


def test_an_ad_stack_module_that_would_not_load_is_noise():
    # 2026-12-16: Chrome's wording names the file; Firefox's does too.
    js = E.js_errors([
        row("Failed to fetch dynamically imported module: https://scripts.grow.me/uid2SdkLoader-D3Ne-ZGC.js",
            name="TypeError"),
        row("error loading dynamically imported module: https://scripts.mediavine.com/tags/x.js", name="TypeError")])
    assert len(js) == 2 and all(v["noise"] for v in js.values())


def test_a_module_of_ours_that_would_not_load_is_not():
    js = E.js_errors([
        row("Failed to fetch dynamically imported module: https://findacrib.com/static/chat.js", name="TypeError"),
        # an ad host only in the query, or as the front of another host
        row("Failed to fetch dynamically imported module: https://findacrib.com/a.js?from=scripts.grow.me",
            name="TypeError"),
        row("Failed to fetch dynamically imported module: https://grow.me.example.net/a.js", name="TypeError"),
        # an address that cannot be read must not stop the report
        row("Failed to fetch dynamically imported module: http://[grow.me/a.js", name="TypeError"),
        # with a stack in our own page it is ours to look at
        row("Failed to fetch dynamically imported module: https://scripts.grow.me/a.js",
            at="https://findacrib.com/:5123")])
    assert len(js) == 5 and not any(v["noise"] for v in js.values())


def test_a_real_error_is_not_noise():
    js = E.js_errors([row("TypeError: undefined is not an object (evaluating 'b.price')", kind="error",
                          at="https://findacrib.com/:4410")])
    assert not any(v["noise"] for v in js.values())


def signin(text, result="error"):
    return {"event": "signin", "visitor_id": "v1", "created_at": "2026-10-17T01:57:43Z",
            "props": {"platform": "ios", "provider": "email", "result": result, "text": text}}


def test_a_wrong_password_is_not_an_app_failure():
    assert not E.app_failures([signin("Invalid login credentials")])


def test_other_signin_errors_still_count():
    assert "Sign-in failed (email)" in E.app_failures([signin("The network connection was lost.")])


def test_cancel_on_googles_consent_page_is_not_an_app_failure():
    r = signin("Error in URL with unspecified error_description.")
    r["props"]["provider"] = "google"
    assert not E.app_failures([r])


APPLE_1000 = "The operation couldn’t be completed. (com.apple.AuthenticationServices.AuthorizationError error 1000.)"


def apple(visitor):
    r = signin(APPLE_1000)
    r["props"]["provider"], r["visitor_id"] = "apple", visitor
    return r


def test_one_phone_without_sign_in_with_apple_is_not_an_app_failure():
    assert not E.app_failures([apple("v1"), apple("v1"), apple("v1")])


def test_two_people_with_apple_1000_still_count():
    out = E.app_failures([apple("v1"), apple("v2")])
    assert out["Sign-in failed (apple)"]["n"] == 2


def test_a_third_party_file_is_noise():
    # 2026-10-27: someone else's rxEngine.wasm; the site ships no WebAssembly.
    wasm = {"event": "js_error", "props": {"msg": "Uncaught RuntimeError: memory access out of bounds",
                                           "src": "-0-production-endpoint-v1/rxEngine.wasm?0ffb634e09e360335251"},
            "visitor_id": "v1", "path": "/", "created_at": "2026-10-28T00:13:16Z"}
    other = {"event": "js_error", "props": {"msg": "TypeError: x is undefined", "src": "https://ads.example/a.js",
                                            "host": "ads.example"},
             "visitor_id": "v1", "path": "/", "created_at": "2026-10-28T00:13:16Z"}
    ours = {"event": "js_error", "props": {"msg": "TypeError: x is undefined", "src": "https://findacrib.com/",
                                           "host": "findacrib.com"},
            "visitor_id": "v1", "path": "/", "created_at": "2026-10-28T00:13:16Z"}
    assert all(v["noise"] for v in E.js_errors([wasm, other]).values())
    assert not any(v["noise"] for v in E.js_errors([ours]).values())


def worth(digest, js=None, **kw):
    args = dict(new_msgs=set(), crash={}, app={}, five={}, tracebacks={}, stale=[], crons={}, claims={})
    args.update(kw)
    return E.worth_emailing(digest, js or {}, **args)


def test_a_digest_of_only_browser_noise_sends_nothing():
    # 2026-11-15's digest: nothing but "plus 64 browser-noise errors".
    noise = E.js_errors([row("operation timed out"), row("UnavailableError")])
    assert all(v["noise"] for v in noise.values())
    assert not worth(True, noise)
    assert not worth(False, noise)


def test_a_quiet_day_sends_nothing():
    assert not worth(True)
    assert not worth(False)


def test_a_digest_with_one_real_error_still_sends():
    real = E.js_errors([row("TypeError: undefined is not an object (evaluating 'b.price')", kind="error",
                            at="https://findacrib.com/:4410"), row("operation timed out")])
    assert worth(True, real)


def test_a_digest_sends_for_server_and_app_problems():
    assert worth(True, five={"/api/x": 1})
    assert worth(True, stale=["hcr.json"])
    assert worth(True, crons={"growth": "down"})
