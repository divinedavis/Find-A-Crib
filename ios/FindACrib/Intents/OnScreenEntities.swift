import AppIntents
import SwiftUI

// On-screen entities (iOS 18.4+): the building or lottery page tells Siri and
// Apple Intelligence which entity it shows, so "is this rent stabilized?" or
// "open this in Maps" can mean the page on screen. AppIntentsTesting reads
// these back as view annotations (FindACribIntentUITests). Ids are checked
// before they are attached; an invalid one attaches nothing.

struct BuildingOnScreen: ViewModifier {
    let bbl: String
    func body(content: Content) -> some View {
        if #available(iOS 18.4, *) {
            content.appEntityIdentifier(BBL.isValid(bbl) ? EntityIdentifier(for: BuildingEntity.self, identifier: bbl) : nil)
        } else {
            content
        }
    }
}

/// The building's street view as an Apple Maps place (iOS 27, BuildingPlace).
struct BuildingPlaceOnScreen: ViewModifier {
    let bbl: String
    func body(content: Content) -> some View {
        if #available(iOS 27.0, *) {
            content.appEntityIdentifier(BBL.isValid(bbl) ? EntityIdentifier(for: BuildingPlace.self, identifier: bbl) : nil)
        } else {
            content
        }
    }
}

struct LotteryOnScreen: ViewModifier {
    let id: Int
    func body(content: Content) -> some View {
        if #available(iOS 18.4, *) {
            content.appEntityIdentifier(LotteryEntity.isValid(id) ? EntityIdentifier(for: LotteryEntity.self, identifier: id) : nil)
        } else {
            content
        }
    }
}
