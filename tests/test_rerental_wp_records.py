"""Reside's re-rentals on the app's and site's list (owner, 2026-11-30: "I
don't see this on the lotteries list in the app" — 146 Linden Blvd Unit 7A
was emailed as a new re-rental but the tiles rendered Reside's board in a
browser and got none of its 20 listings)."""
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "pipeline"))

import featured_rerentals as fr   # noqa: E402
import rerental_feeds as rf       # noqa: E402

BOARD = rf.WP_BOARDS["Reside New York LLC"]
LINDEN = ("<p>Welcome to 146 Linden Blvd Apartment &#8211; Unit 7A</p><p>Click here to apply</p>"
          "<p>Amenities: Gym, Laundry Room (Card Operated)*, Backyard (*Additional Fees Apply)</p>"
          "<p>Pool access will be an additional $750 for the season</p>"
          "<p>&#x1f4b5; Rent &amp; Income Eligibility Guidelines:</p>"
          "<p>Unit Size Rent AMI Household Size Minimum &#8211; Maximum Income</p>"
          "<p>1 BDR $2,188.83 130% 1 person $84,646 -$154,540</p><p>2 people $84,646 -$176,410</p>")
ROWS = [
    {"title": {"rendered": "146 Linden Blvd Apartment &#8211; Unit 7A"}, "link": "https://residenewyork.com/property/146-linden-blvd-apartment-unit-7a/",
     "status": "publish", "content": {"rendered": LINDEN}, "featured_media": 11, "property-city": [134], "neighborhood": [7],
     "acf": {"photo_gallery": {"property_gallery": [[{"full_image_url": "https://residenewyork.com/wp-content/uploads/a.jpg"},
                                                      {"full_image_url": "https://residenewyork.com/wp-content/uploads/b.jpg"},
                                                      {"full_image_url": "https://evil.example/c.jpg"}]]}}},
    {"title": {"rendered": "2 Blue Slip Apartment &#8211; Unit 8A"}, "link": "https://residenewyork.com/property/2-blue-slip-apartment-unit-8a/",
     "status": "publish", "content": {"rendered": "<p>Studio $2,588.48 130% 1 person $98,938 &#8211; $154,440</p>"}, "featured_media": 0, "property-city": [140], "neighborhood": []},
    {"title": {"rendered": "Evil row"}, "link": "https://evil.example/x", "status": "publish", "content": {"rendered": ""}, "property-city": []},
]


def fetch(url, timeout=None):
    if "/property-status?" in url:
        return [{"id": 580, "slug": "open-market"}]
    if "/property?" in url:
        assert "property-status=580" in url and "content" in url
        return ROWS
    if "/property-city?" in url:
        return [{"id": 134, "name": "Brooklyn"}, {"id": 140, "name": "Greenpoint"}]
    if "/neighborhood?" in url:
        return [{"id": 7, "name": "Flatbush"}]
    if "/media?" in url:
        return [{"id": 11, "source_url": "https://residenewyork.com/wp-content/uploads/linden.jpg", "media_details": {"width": 1200}},
                {"id": 12, "source_url": "https://evil.example/x.jpg", "media_details": {"width": 1200}}]
    raise AssertionError(url)


def records():
    return rf.wp_records("Reside New York LLC", BOARD, "https://residenewyork.com/property-status/open-market/",
                         fetch=fetch, geo=lambda street: ("11222", "Brooklyn"))


def test_linden_reaches_the_list_with_rent_beds_photo_and_link():
    r = next(x for x in records() if x["address"].startswith("146 Linden"))
    assert r["address"] == "146 Linden Blvd, Brooklyn, NY" and r["borough"] == "Brooklyn"
    assert r["title"] == "Unit 7A"
    assert (r["money_kind"], r["money_low"]) == ("rent", 2189)        # $2,188.83 rounds; not the $750 pool fee
    assert r["gallery_src"] == ["https://residenewyork.com/wp-content/uploads/a.jpg",
                                "https://residenewyork.com/wp-content/uploads/b.jpg"], "their gallery, their host only"
    assert r["beds"] == "1"
    assert r["image_src"] == "https://residenewyork.com/wp-content/uploads/linden.jpg"
    assert r["href"].endswith("146-linden-blvd-apartment-unit-7a/") and r["href_kind"] == "listing"


def test_a_neighbourhood_city_is_looked_up_as_a_borough():
    r = next(x for x in records() if x["address"].startswith("2 Blue Slip"))
    assert r["borough"] == "Brooklyn" and r["address"] == "2 Blue Slip, Brooklyn, NY 11222"


def test_rows_without_a_street_or_off_site_are_left_out():
    assert len(records()) == 2


def test_the_browser_sweep_skips_rest_boards():
    assert "Reside New York LLC" in fr.WP_BOARDS


def test_money_rounds_cents():
    assert fr.money_val("2,188.83") == 2189 and fr.money_val("2,188.49") == 2188
    assert fr.money_val("154.440.00") == 154440 and fr.money_val("3,756") == 3756
