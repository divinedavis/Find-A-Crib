"""The washer-and-dryer answer reaches each feed: the city's lotteries
(housing_connect.py), the state's (scrape_hcr.py) and the re-rentals
(flyer_reader.py). Owner, 2026-12-31."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "pipeline"))
import flyer_reader as fr  # noqa: E402
import housing_connect as hc  # noqa: E402
import scrape_hcr  # noqa: E402


def advert(*names):
    return {"photos": [], "amenities": [{"isBuildingLevel": False, "name": n} for n in names]}


def test_a_lottery_takes_its_answer_from_the_citys_amenity_list():
    out = [{"id": 1}, {"id": 2}, {"id": 3}, {"id": 4}]
    adverts = {1: advert("Pet-friendly", "Washers and dryers in units", "Shared laundry room"),
               2: advert("Shared laundry room", "Dishwasher in unit"),
               3: advert("Dishwasher in unit", "Dog washing station"),
               4: None}
    cache = hc.add_photos(out, fetcher=adverts.get, pause=0, now=1000)
    assert out[0]["laundry"] == "in_unit" and out[1]["laundry"] == "building"
    assert "laundry" not in out[2] and "laundry" not in out[3]     # says nothing / the call failed: unknown
    assert cache["1"]["laundry"] == "in_unit" and cache["3"]["laundry"] is None


def test_a_photo_cache_from_before_the_change_is_read_once_more_then_kept():
    calls = []
    def fetch(i):
        calls.append(i)
        return advert("Shared laundry room")
    cache = {"7": {"at": 0, "images": []}}                          # no "laundry" key
    out = [{"id": 7}]
    hc.add_photos(out, fetcher=fetch, pause=0, cache=cache, now=600)
    assert calls == [7] and out[0]["laundry"] == "building"
    out = [{"id": 7}]
    hc.add_photos(out, fetcher=fetch, pause=0, cache=cache, now=1200)
    assert calls == [7] and out[0]["laundry"] == "building"         # from the cache now


def test_a_bad_cache_value_never_reaches_the_feed():
    out = [{"id": 9}]
    hc.add_photos(out, fetcher=lambda i: None, pause=0, cache={"9": {"at": 0, "images": [], "laundry": "<script>"}}, now=10)
    assert "laundry" not in out[0]
    for bad in (None, [], "x", {"amenities": "Shared laundry room"}, {"amenities": [None, "laundry", {"name": 5}]}):
        assert hc.laundry_of(bad) is None, bad


def test_state_lotteries_new_and_stored():
    rows = [{"id": "a", "desc": "Elevator, on-site superintendent, laundry facilities.", "info": None},
            {"id": "b", "desc": "Quiet street near transit.", "info": "www.example.com"},
            {"id": "c", "desc": "cut off text", "info": None, "laundry": "in_unit"},   # read from the full text when fetched
            {"id": "d", "desc": None, "info": None, "laundry": "bogus"}]
    scrape_hcr.note_laundry(rows)
    assert rows[0]["laundry"] == "building" and "laundry" not in rows[1]
    assert rows[2]["laundry"] == "in_unit" and "laundry" not in rows[3]


def test_a_re_rental_entry_gains_and_loses_the_key():
    e = {"units": []}
    assert fr.note_laundry(e, "Amenities: In-Unit Washer/Dryer, Fitness Center") == "in_unit" and e["laundry"] == "in_unit"
    assert fr.note_laundry(e, "The page changed and says nothing now.") is None and "laundry" not in e
    assert fr.note_laundry(e, "") is None and "laundry" not in e


def test_a_board_is_fetched_once_for_all_its_listings():
    calls = []
    def text_of(url, render=False):
        calls.append(url)
        return ("1 Example Avenue. Unit 2A | Bronx, NY | Rent: $2,000 | Laundry room in the basement | "
                "9 Sample Street. Unit 4B | Brooklyn, NY | Rent: $2,400 | In-unit washer and dryer")
    fr.listing_page.text_of = text_of
    pages = {}
    a = {"href_kind": "agent_page", "address": "1 Example Avenue. Unit 2A", "href": "https://example.com/board#:~:text=1%20Example"}
    b = {"href_kind": "agent_page", "address": "9 Sample Street. Unit 4B", "href": "https://example.com/board#:~:text=9%20Sample"}
    ea, eb = {}, {}
    fr.note_laundry(ea, fr.board_slice(a, pages=pages))
    fr.note_laundry(eb, fr.board_slice(b, pages=pages))
    assert calls == ["https://example.com/board"]
    # Each listing gets its own block's answer, not its neighbour's.
    assert ea["laundry"] == "building" and eb["laundry"] == "in_unit"


def test_the_api_copy_of_the_reader_ships_with_the_module_it_imports():
    text = (Path(__file__).resolve().parent.parent / "scripts" / "deploy_api.sh").read_text()
    assert "flyer_reader.py laundry.py" in text
