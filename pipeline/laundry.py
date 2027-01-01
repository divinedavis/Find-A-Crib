#!/usr/bin/env python3
"""Does a listing say it has a washer and dryer? (owner, 2026-12-31: "Is it
possible to find if a place has a washer or dryer and put it on the rerental
or lottery cards?", then "When found, we should put washer and dryer there or
say unknown or no washer dryer").

One answer per listing, from the listing's own words and nothing else:

    in_unit      a washer and dryer in the apartment
    some_units   ...in some of the apartments ("in select units")
    building     a laundry room, or a washer and dryer the listing does not
                 place in the apartment
    none         the listing says there is no laundry
    None         the listing says nothing: the card reads "unknown"

No model reads anything here: these are fixed phrases, so the answer can be
checked by eye against the source and costs nothing. The phrases are strict
on purpose. Telling a renter an apartment has its own washer when the flyer
said "Shared laundry room, Dishwasher in unit" is worse than saying unknown,
and that exact pair fooled the first, looser pattern on 2 of 12 listings.

The text is a third party's (a flyer, an agent's page, the city's feed). It
is only ever matched against; the one thing that leaves this module is one
of the four words above.
"""
import re

IN_UNIT, SOME_UNITS, BUILDING, NONE = "in_unit", "some_units", "building", "none"
VALUES = (IN_UNIT, SOME_UNITS, BUILDING, NONE)
MAX_CHARS = 40000

# "washer and dryer", "washer/dryer", "washer-dryer", "W/D", "washing machine".
# Never the tail of "dishwasher" ("Dishwasher in unit" is on a third of the
# city's lottery pages).
_WD = (r"(?:(?<![a-z])(?<!dish )(?:washers?|washing\s+machines?)\s*(?:and|&|\+|/|-|,)?\s*(?:clothes\s+)?dryers?"
       r"|(?<![a-z])w\s?/\s?d(?![a-z]))")
_WASHER = r"(?:(?<![a-z])(?<!dish )(?:washers?|washing\s+machines?)(?![a-z]))"
_HOME = r"(?:units?|apartments?|homes?|residences?|suites?)"
# An amenity list read off a page can lose its line breaks, so "Card operated
# laundry" and "In-unit broadband" arrive as one run of words. "in unit" only
# counts for the laundry when the next words are not another amenity.
_NOT_NEXT = r"(?![ \t]+(?:broadband|internet|wi-?fi|dishwashers?|microwaves?|storage|heat(?:ing)?|air\b|a/?c\b|cooling|thermostats?))"

# "in-unit washer and dryer", "in unit W/D", "in-unit laundry" (not "in-unit
# laundry room", which is a list losing its breaks again).
_BEFORE = re.compile(
    r"\bin[- ]?(?:unit|home|apartment|suite)\s+(?:" + _WD + "|" + _WASHER
    + r"|laundry(?!\s+(?:rooms?|facilit|cent(?:er|re)|lounge|card)))", re.I)
# "washers and dryers in units", "Washer Dryer access in unit", "W/D in every
# apartment", "laundry in unit".
_TAIL = (r"\s+(?:(?:access|hook-?ups?|connections?|included|provided|available|is|are)\s+){0,2}"
         r"in[- ](?:(?:each|every|the|all|your|most|some|select|many)\s+){0,2}" + _HOME + r"\b")
_AFTER = re.compile(r"(?:" + _WD + "|" + _WASHER + r")" + _TAIL + r"|(?<![a-z])laundry" + _TAIL + _NOT_NEXT, re.I)
# "Each unit boasts modern kitchens, dishwasher, washer/dryer, high ceilings"
# (299 East 161st Street, 2026-12-31: read as the building's shared room,
# which the same page also lists). The washer must be in the same sentence
# as "each unit has", and not placed somewhere else by the words after it.
_EACH = re.compile(
    r"\b(?:each|every|all)\s+(?:of\s+the\s+)?" + _HOME
    + r"\s+(?:boasts?|features?|has|have|includes?|comes?\s+with|come\s+equipped\s+with|offers?|(?:is|are)\s+equipped\s+with)\b"
    r"[^.;!?\n|]{0,140}?(?:" + _WD + "|" + _WASHER + r")", re.I)
_ELSEWHERE = re.compile(r"[^.;!?\n|]{0,40}\b(?:basement|floor|lobby|building|shared|common|laundry\s+room|hook-?ups?|connections?)\b", re.I)
_SOME = re.compile(r"\b(?:select|selected|some|most|majority|certain|many)\b", re.I)
_HOOKUP = re.compile(r"hook-?ups?|connections?", re.I)
# "in-unit washer/dryers in majority of family size units"
_SOME_NEXT = re.compile(r"\s*(?:in|for)\s+(?:(?:the|a)\s+)?(?:select|selected|some|most|majority|certain|many)\b", re.I)

# Said outright: "no laundry", "no washer/dryer", "washers are not permitted".
_NO = re.compile(
    r"\b(?:no|without)\s+(?:(?:in[- ]?unit|on[- ]?site|shared)\s+)?(?:laundry|" + _WD + "|" + _WASHER + r")"
    r"|(?:laundry|" + _WD + "|" + _WASHER + r")\s+(?:(?:is|are)\s+)?not\s+(?:available|included|provided|permitted|allowed)", re.I)

# Anywhere else in the building: a laundry room, or a washer and dryer the
# listing does not place in the apartment.
_ANY = re.compile(r"(?<![a-z])laundry(?![a-z])|" + _WD, re.I)
# ...but not the laundromat down the street, or a wash-and-fold service.
_NEARBY_BEFORE = re.compile(r"(?:near(?:by)?|close\s+to|steps\s+(?:from|to)|blocks?\s+(?:from|to)|across\s+from|walk\s+to)\s+(?:(?:a|the|local)\s+)?$", re.I)
_NEARBY_AFTER = re.compile(r"^\s*(?:nearby|near\b|across\b|around\s+the\s+corner|on\s+the\s+block|services?\b|pick-?up|delivery|hook-?ups?|connections?)", re.I)


def _negated(text, start):
    """True when the words just before `start` are "no" or "without"."""
    return bool(re.search(r"\b(?:no|without)\s+(?:(?:on[- ]?site|shared)\s+)?$", text[max(0, start - 20):start], re.I))


def classify(text):
    """One of VALUES, or None when the text says nothing about laundry."""
    if not isinstance(text, str) or not text:
        return None
    text = text[:MAX_CHARS]
    some = False
    for rx in (_BEFORE, _AFTER):
        for m in rx.finditer(text):
            if _negated(text, m.start()) or _HOOKUP.search(m.group(0)):
                continue
            if _SOME.search(m.group(0)) or _SOME_NEXT.match(text, m.end()):
                some = True
                continue
            return IN_UNIT
    for m in _EACH.finditer(text):
        if not _ELSEWHERE.match(text, m.end()) and not re.search(r"\baccess\s+to\b", m.group(0), re.I):
            return IN_UNIT
    if some:
        return SOME_UNITS
    said_no = bool(_NO.search(text))
    for m in _ANY.finditer(text):
        if _negated(text, m.start()) or _NO.match(text, m.start()):
            continue
        if _NEARBY_BEFORE.search(text[max(0, m.start() - 30):m.start()]) or _NEARBY_AFTER.search(text[m.end():m.end() + 30]):
            continue
        return BUILDING
    return NONE if said_no else None


def from_amenities(names):
    """The city's own amenity list for a lottery ("Washers and dryers in
    units", "Shared laundry room"), one name a line so two names never read
    as one phrase."""
    if not isinstance(names, (list, tuple)):
        return None
    return classify("\n".join(n.strip() for n in names if isinstance(n, str))[:MAX_CHARS])


def clean(value):
    """`value` if it is one of ours, else None: for anything read back from
    a cache or a feed before it reaches a page."""
    return value if value in VALUES else None


if __name__ == "__main__":
    import sys
    print(classify(sys.stdin.read()))
