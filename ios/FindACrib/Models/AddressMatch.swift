import Foundation

/// Is a typed New York address on the rent-stabilized list? (owner,
/// 2026-12-25: "If someone types in an address we should show the violations
/// of that building and other free data on it but also note that it's not
/// rent stabilized if it not rent stabilized".)
///
/// NYC Planning's GeoSearch gives the address its tax lot (BBL), and the list
/// is keyed on the same lot, so the lot answers it nearly every time (33 of
/// 34 sampled 2026-12-25). The rest is for the lots that disagree: the state
/// types 5,119 buildings as a range of house numbers ("183 TO 185 SULLIVAN
/// ST"), and the City now and then files the door under the lot next to it.
/// The website's index.html has the same rules (listedAt); keep them in step.
enum AddressMatch {
    /// Words in a street name that do not tell two streets apart.
    private static let noise: Set<String> = [
        "N", "S", "E", "W", "NORTH", "SOUTH", "EAST", "WEST", "ST", "STREET", "AVE", "AVENUE", "RD", "ROAD",
        "PL", "PLACE", "BLVD", "BOULEVARD", "PKWY", "PARKWAY", "DR", "DRIVE", "CT", "COURT", "LN", "LANE",
        "TER", "TERRACE", "SAINT", "THE", "TO",
    ]

    /// "W 13TH ST" and "WEST 13 STREET" both come to ["13"].
    static func core(_ street: String) -> Set<String> {
        let plain = street.uppercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
        let words = plain.split(separator: " ").map { w -> String in
            let s = String(w)
            guard let last = s.unicodeScalars.dropLast(2).last, CharacterSet.decimalDigits.contains(last),
                  ["ST", "ND", "RD", "TH"].contains(String(s.suffix(2))) else { return s }
            return String(s.dropLast(2))
        }
        return Set(words.filter { !$0.isEmpty && !noise.contains($0) })
    }

    /// "475" → 475, "144-30" → 30 (Queens: the part after the dash is the door).
    static func number(_ house: String) -> Int? {
        let door = house.split(separator: "-").last.map(String.init) ?? house
        return Int(door.filter(\.isNumber))
    }

    /// The Queens block half of "144-30", or "".
    static func prefix(_ house: String) -> String {
        house.contains("-") ? String(house.split(separator: "-").first ?? "") : ""
    }

    /// ("185", "SULLIVAN STREET") from "185 SULLIVAN STREET, New York, NY, USA".
    static func split(label: String) -> (house: String, street: String)? {
        let first = label.components(separatedBy: ", ").first ?? label
        guard let gap = first.firstIndex(of: " ") else { return nil }
        let house = String(first[..<gap]), street = String(first[first.index(after: gap)...]).trimmingCharacters(in: .whitespaces)
        guard house.first?.isNumber == true, !street.isEmpty else { return nil }
        return (house, street)
    }

    /// The building on the list at this address: by tax lot, else an entry on
    /// the same block and street whose number, or range of numbers on that
    /// side of the street, takes the typed one in.
    static func listed(label: String, bbl: String, byBBL: [String: Building], buildings: [Building]) -> Building? {
        if let hit = byBBL[bbl] { return hit }
        guard bbl.count == 10, let typed = split(label: label), let n = number(typed.house) else { return nil }
        let block = bbl.prefix(6), pre = prefix(typed.house), streetCore = core(typed.street)
        guard !streetCore.isEmpty else { return nil }
        for b in buildings where b.bbl.hasPrefix(block) {
            let parts = b.a.components(separatedBy: " ")
            guard parts.count >= 2, let lo = number(parts[0]), prefix(parts[0]) == pre else { continue }
            var hi: Int? = nil
            var street = parts.dropFirst().joined(separator: " ")
            if parts.count >= 4, parts[1] == "TO" {
                hi = number(parts[2])
                street = parts.dropFirst(3).joined(separator: " ")
            }
            guard !core(street).isDisjoint(with: streetCore) else { continue }
            if let hi { if lo <= n, n <= hi, n % 2 == lo % 2 { return b } }
            else if lo == n { return b }
        }
        return nil
    }

    /// Is a re-rental's address ("185 Sullivan Street, Apt 2") this building
    /// on the list? For the Live Activity about a saved home (2026-12-28), so
    /// it errs toward no: the house number must fit, the street must share a
    /// naming word, and the listing must also say where it is, either the
    /// same borough or a point within 400 metres. A listing that gives
    /// neither is not matched; "100 Broadway" is in four boroughs.
    static func matches(address: String, borough: String?, lat: Double? = nil, lng: Double? = nil, building b: Building) -> Bool {
        guard let typed = split(label: address), let n = number(typed.house) else { return false }
        // "SULLIVAN STREET APT 2": the unit's own number is not a street word.
        var typedStreet = typed.street.uppercased()
        for mark in [" APT", " UNIT", " #", " STE", " FL "] {
            if let r = typedStreet.range(of: mark) { typedStreet = String(typedStreet[..<r.lowerBound]) }
        }
        let streetCore = core(typedStreet)
        let parts = b.a.components(separatedBy: " ")
        guard !streetCore.isEmpty, parts.count >= 2, let lo = number(parts[0]), prefix(parts[0]) == prefix(typed.house) else { return false }
        var hi: Int? = nil
        var street = parts.dropFirst().joined(separator: " ")
        if parts.count >= 4, parts[1] == "TO" {
            hi = number(parts[2])
            street = parts.dropFirst(3).joined(separator: " ")
        }
        guard !core(street).isDisjoint(with: streetCore) else { return false }
        if let hi { guard lo <= n, n <= hi, n % 2 == lo % 2 else { return false } } else if lo != n { return false }
        if let lat, let lng, b.lat != 0 {
            let dy = (lat - b.lat) * 111_000, dx = (lng - b.lng) * 111_000 * cos(b.lat * .pi / 180)
            return (dx * dx + dy * dy).squareRoot() <= 400
        }
        guard let borough = borough?.trimmingCharacters(in: .whitespaces), !borough.isEmpty else { return false }
        return borough.caseInsensitiveCompare(Borough.name(b.b)) == .orderedSame || borough.caseInsensitiveCompare(b.b) == .orderedSame
    }

    /// "185 sullivan st" is an address; "10001", "2 bedroom" and "bronx" are
    /// not. Decides whether the location box asks GeoSearch at all.
    static func looksLikeAddress(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.count >= 6, t.count <= 80, t.first?.isNumber == true else { return false }
        if t.range(of: #"\b(?:br|bd|bdr|bdrm|beds?|bedrooms?|bedrm|studios?)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return false }
        return t.range(of: #"^\d[\d-]*[a-z]?\s+[a-z0-9]"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// The borough code the list uses, from the lot's first digit.
    static func boroughCode(bbl: String) -> String {
        switch bbl.first { case "1": "M"; case "2": "Bx"; case "3": "Bk"; case "4": "Q"; case "5": "SI"; default: "" }
    }
}

extension Casa.Place {
    /// A made-up address on a lot that does not exist, for `--address-demo`.
    static let demoOffList = Casa.Place(label: "1 EXAMPLE AVENUE, Brooklyn, NY, USA", bbl: "3999990001", lat: 40.6836, lng: -73.9685)

    /// The lot as a bare building, for the records screens: an address and a
    /// lot number, and nothing banked.
    var asBuilding: Building {
        Building(bbl: bbl, b: AddressMatch.boroughCode(bbl: bbl),
                 a: (label.components(separatedBy: ", ").first ?? label).uppercased(),
                 z: nil, lat: lat, lng: lng)
    }
}

extension DataStore {
    /// The rent-stabilized building at this address, or nil when the list
    /// does not hold one. New York only: the list on hand is the city's.
    func listed(at place: Casa.Place) -> Building? {
        guard city.isNYC else { return nil }
        return AddressMatch.listed(label: place.label, bbl: place.bbl, byBBL: byBBL, buildings: buildings)
    }
}
