import Foundation

/// Directions to a listing in Apple Maps (owner, 2026-12-03: "Make the top
/// right button 3 dots instead of a share button and put directions in there
/// and pull up Apple Maps when someone clicks on it"). Maps opens with the
/// route from where the phone is, in the person's own default travel mode.
enum Directions {
    /// maps.apple.com is Apple Maps' own link: the Maps app opens it on an
    /// iPhone (and a browser shows the same place on a Mac).
    static func url(address: String, borough: String? = nil, lat: Double? = nil, lng: Double? = nil) -> URL? {
        var q: [URLQueryItem] = []
        if let lat, let lng {
            q.append(.init(name: "daddr", value: String(format: "%.6f,%.6f", lat, lng)))
            q.append(.init(name: "q", value: address))
        } else {
            q.append(.init(name: "daddr", value: place(address, borough: borough)))
        }
        var c = URLComponents(string: "https://maps.apple.com/")!
        c.queryItems = q
        return c.url
    }

    /// "2337 Bedford Avenue" -> "2337 Bedford Avenue, Brooklyn, NY": a bare
    /// street is ambiguous across five boroughs (and other states).
    static func place(_ address: String, borough: String?) -> String {
        let a = address.trimmingCharacters(in: .whitespaces)
        if a.range(of: #",\s*(NY|New York)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { return a }
        if let b = borough, !b.isEmpty, a.range(of: b, options: .caseInsensitive) == nil { return "\(a), \(b), NY" }
        return "\(a), NY"
    }
}
