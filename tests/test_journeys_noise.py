"""The live journeys' ad-noise filter (tests/journeys.py ad_noise): a failed
ad tracking image is the ad stack's, one of ours is not (2026-11-06)."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import journeys  # noqa: E402


class Msg:
    def __init__(self, text, url="https://findacrib.com/"):
        self.text, self.location = text, {"url": url}


def test_a_failed_third_party_ad_image_is_noise():
    assert journeys.ad_noise(Msg("Cannot load image https://ila3.co/o/676718?p=2306&aff_clickid=x&sub1=emxdigital"))


def test_one_of_our_images_failing_is_not():
    assert not journeys.ad_noise(Msg("Cannot load image https://findacrib.com/static/icons/app.png"))
    assert not journeys.ad_noise(Msg("Cannot load image https://data.cityofnewyork.us/x.png"))


def test_an_ad_frames_unknown_viewport_key_is_noise_and_no_page_of_ours_has_it():
    # 2026-12-15: failed phone:search_address on the live run, passed on the re-run.
    msg = 'Viewport argument key "target-densitydpi" not recognized and ignored.'
    assert journeys.ad_noise(Msg(msg))
    assert journeys.ad_noise(Msg(msg, url=""))
    assert not journeys.ad_noise(Msg('Viewport argument key "widht" not recognized and ignored.'))
    web = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "web")
    for root, _, files in os.walk(web):
        for name in files:
            if name.endswith((".html", ".js")):
                with open(os.path.join(root, name), encoding="utf-8", errors="ignore") as f:
                    assert "target-densitydpi" not in f.read(), os.path.join(root, name)
