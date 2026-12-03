#!/usr/bin/env python3
"""Text-block boards (Tax Solute's Google Site, 2026-12-03).

The DOM pass tied only "name + Brooklyn, NY" to six of the site's cards, so
they had no rent and were dropped, both new lease-ups among them; 3128 Bailey
Ave was never a card. text_blocks() reads the page's text building by
building and merge_text_blocks() fills those cards in."""
import os
import sys
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "pipeline"))
import featured_rerentals as fr  # noqa: E402

PAGE = """Re-Rentals Availabilities
   Initial Lease-Up
12 Rockwell Place & 625 Fulton Street Apartments
Brooklyn, NY
Unit Size: 0 - 2
Household size: 1 - 5
     INCOME GUIDELINES - 2 BED, $4,244
 2 PEOPLE \t$159,086 - $176,410
INCOME GUIDELINES - 1 BED, $3,595
      1 PERSON \t$131,898 - $154,440
INCOME GUIDELINES - Studio, $3,385
     1 PERSON \t$122,503 - $154,440
Download application - Studio
Download application - 1 BED
Unit on Hold
156 Erasmus St.
Brooklyn, NY
Unit Size: 2
Household size: 2-5
Rent: $2,937.84   (rent increase may apply)
INCOME GUIDELINES
  2 PEOPLE $115,605.94    - $176,410.00
Download application
3128 Bailey Ave.
Bronx , NY
Unit Size: 1
Household size: 1-3
Rent: $3,188.74  (rent increase may apply)
INCOME GUIDELINES
      1 PERSON $118,928.23    -$154,440.00
Download application
Mail the Completed Application To:
Tax Solute Consulting
670 Flushing Avenue, Suite 316
Brooklyn, NY 11206
"""


def card(addr, lines, heading=None):
    return {"addr": addr, "heading": heading or addr, "lines": lines, "href": "https://example.test/#h.x",
            "img": None, "imgW": 0, "imgH": 0, "probe": None}


class TextBlocks(unittest.TestCase):
    def test_one_block_per_building_ending_at_its_application(self):
        blocks = fr.text_blocks(PAGE)
        self.assertEqual([b[0] for b in blocks],
                         ["12 Rockwell Place & 625 Fulton Street Apartments", "156 Erasmus St.", "3128 Bailey Ave."])
        self.assertNotIn("Unit on Hold", blocks[0], "the next card's badge is not this building's")
        self.assertIn("2 BED rent: $4,244", blocks[0], "a lease-up's heading amount is that size's rent")
        self.assertIn("Studio rent: $3,385", blocks[0])
        self.assertFalse(any("Flushing" in l for b in blocks for l in b), "the mailing address is no building")

    def test_cards_without_money_are_filled_and_missed_buildings_added(self):
        cands = [card("12 Rockwell Place & 625 Fulton Street Apartments", ["12 Rockwell Place & 625 Fulton Street Apartments", "Brooklyn, NY"]),
                 card("156 Erasmus St.", ["156 Erasmus St.", "Brooklyn, NY", "Unit Size: 2", "Rent: $2,937.84"])]
        out = fr.merge_text_blocks(cands, fr.text_blocks(PAGE), "https://example.test/")
        recs = {r["address"]: r for r in (fr.parse_card(c, "Tax Solute Consulting", "https://example.test/") for c in out) if r}
        rock = next(r for a, r in recs.items() if a.startswith("12 Rockwell"))
        self.assertEqual((rock["money_kind"], rock["money_low"], rock["money_high"]), ("rent", 3385, 4244))
        bailey = next(r for a, r in recs.items() if a.startswith("3128 Bailey"))
        self.assertEqual((bailey["money_kind"], bailey["money_low"], bailey["beds"]), ("rent", 3189, "1"))
        self.assertIsNone(out[-1]["img"], "an added building gets no guessed photo")
        erasmus = next(r for a, r in recs.items() if a.startswith("156 Erasmus"))
        self.assertEqual(erasmus["money_low"], 2938, "a card that already had its rent is unchanged")

    def test_a_card_with_only_the_lease_up_heading_reads_its_rent(self):
        c = card("532 Neptune Avenue Apartments", ["532 Neptune Avenue Apartments", "Brooklyn, NY", "Unit Size: 2",
                                                   "INCOME GUIDELINES - 2 BED, $3,495", "2 PEOPLE $133,406 - $176,410"])
        out = fr.merge_text_blocks([c], [], "https://example.test/")
        r = fr.parse_card(out[0], "Tax Solute Consulting", "https://example.test/")
        self.assertEqual((r["money_kind"], r["money_low"]), ("rent", 3495))

    def test_only_tax_solute_is_read_this_way(self):
        import json
        pages = json.load(open(os.path.join(ROOT, "data", "rerental_pages.json")))["pages"]
        self.assertEqual([n for n, m in pages.items() if m.get("text_blocks")], ["Tax Solute Consulting"])


if __name__ == "__main__":
    unittest.main()
