import CryptoKit
import PDFKit
import XCTest
import GoogleMobileAds
import MapKit
@testable import FindACrib

@MainActor
final class CommentsStoreTests: XCTestCase {
    private func c(_ id: UUID = UUID(), parent: UUID? = nil, at: Date = Date(), likes: [UUID] = []) -> CommentsStore.Comment {
        CommentsStore.Comment(id: id, userID: UUID(), author: "Ada L", body: "hi", createdAt: at, parentID: parent, likedBy: likes)
    }

    func testThreadsLeadWithTheMostLikedCommentAndReply() {
        let now = Date()
        let quiet = UUID(), popular = UUID(), fresh = UUID(), topReply = UUID()
        let all = [c(quiet, at: now.addingTimeInterval(-300)),
                   c(popular, at: now.addingTimeInterval(-200), likes: [UUID(), UUID()]),
                   c(fresh, at: now.addingTimeInterval(-10)),
                   c(parent: popular, at: now.addingTimeInterval(-150)),
                   c(topReply, parent: popular, at: now.addingTimeInterval(-100), likes: [UUID()]),
                   c(parent: popular, at: now.addingTimeInterval(-50))]
        let t = CommentsStore.threads(all)
        XCTAssertEqual(t.map(\.0.id), [popular, fresh, quiet], "most liked first; a tie goes to the newest")
        XCTAssertEqual(t[0].1.count, 3, "every reply stays in the thread for View more")
        XCTAssertEqual(t[0].1.first?.id, topReply, "the reply shown first is the most liked")
        XCTAssertTrue(t[0].1[1].createdAt < t[0].1[2].createdAt, "tied replies read oldest first")
        XCTAssertTrue(t[1].1.isEmpty)
    }

    func testAgoMatchesTheWebsitesWording() {
        let now = Date()
        XCTAssertEqual(CommentsStore.ago(now.addingTimeInterval(-60), now: now), "just now")
        XCTAssertEqual(CommentsStore.ago(now.addingTimeInterval(-4 * 3600), now: now), "4h")
        XCTAssertEqual(CommentsStore.ago(now.addingTimeInterval(-3 * 86_400), now: now), "3d")
        XCTAssertFalse(CommentsStore.ago(now.addingTimeInterval(-90 * 86_400), now: now).hasSuffix("d"), "older than a month reads as a date")
    }

    func testLikeAndOwnershipAreByUserID() {
        let mine = UUID(), other = UUID()
        var x = c(likes: [other])
        XCTAssertFalse(x.isLiked(by: mine)); XCTAssertTrue(x.isLiked(by: other))
        XCTAssertFalse(x.isLiked(by: nil), "signed out, nothing reads as liked")
        x.likedBy.append(mine)
        XCTAssertTrue(x.isLiked(by: mine)); XCTAssertEqual(x.likes, 2)
        XCTAssertFalse(x.isMine(nil))
    }

    func testBlockingAndReportingHideTheRightRows() {
        let me = UUID(), troll = UUID(), other = UUID()
        let top = UUID(), trollTop = UUID(), reported = UUID()
        func c(_ id: UUID, by: UUID, parent: UUID? = nil) -> CommentsStore.Comment {
            CommentsStore.Comment(id: id, userID: by, author: "x", body: "b", createdAt: Date(), parentID: parent, likedBy: [])
        }
        let all = [c(top, by: other), c(trollTop, by: troll), c(reported, by: other),
                   c(UUID(), by: troll, parent: top),      // the troll's reply under someone else
                   c(UUID(), by: me, parent: trollTop)]    // my reply under the troll
        let left = CommentsStore.visible(all, blocked: [troll], reported: [reported])
        XCTAssertEqual(left.map(\.id), [top], "a blocked person's comments and replies go, and so does the reply under them")
        XCTAssertEqual(CommentsStore.visible(all, blocked: [], reported: []).count, all.count, "no blocks, nothing hidden")
    }

    func testTheWordFilterCatchesSlursWithoutEatingOrdinaryWords() {
        XCTAssertTrue(CommentsStore.isObjectionable("this super is a retard"))
        XCTAssertTrue(CommentsStore.isObjectionable("KYS"), "matched case-insensitively")
        XCTAssertTrue(CommentsStore.isObjectionable("kill yourself"), "phrases too")
        XCTAssertFalse(CommentsStore.isObjectionable("the radiator is classic prewar"), "'classic' contains no slur")
        XCTAssertFalse(CommentsStore.isObjectionable("Scunthorpe Ave has a nice super"))
        XCTAssertFalse(CommentsStore.isObjectionable("great building, quiet block"))
    }

    func testTimestampParsingHandlesBothShapesPostgrestSends() {
        XCTAssertEqual(Int(CommentsStore.date("2026-09-20T17:04:05.123456+00:00").timeIntervalSince1970),
                       Int(CommentsStore.date("2026-09-20T17:04:05+00:00").timeIntervalSince1970))
        XCTAssertGreaterThan(CommentsStore.date("2026-09-20T17:04:05+00:00").timeIntervalSince1970, 1_700_000_000)
    }
}

/// Your Crib (owner, 2026-10-15): 311 calls on a building, pests first, and
/// six months of NYPD reports within half a mile.
final class CasaTests: XCTestCase {
    private func call(_ type: String, _ d: String? = nil, status: String = "Closed") -> Casa.Call {
        Casa.Call(unique_key: UUID().uuidString, created_date: "2026-10-12T14:00:33.000", complaint_type: type,
                  descriptor: d, status: status, agency: "HPD")
    }

    /// "W 42Nd Street" was .capitalized's doing (2026-10-17 screenshots).
    func testPlaceShortKeepsOrdinalsLowercase() {
        let p = Casa.Place(label: "350 WEST 42ND STREET, New York, NY, USA", bbl: "1", lat: 0, lng: 0)
        XCTAssertEqual(p.short, "350 West 42nd Street, New York")
        XCTAssertEqual(Casa.Place(label: "1 E 1ST ST", bbl: "1", lat: 0, lng: 0).short, "1 E 1st St")
    }

    /// A year is not a quantity: "Built 1,964" came from formatting the Int.
    func testBuiltYearHasNoGroupingSeparator() {
        XCTAssertEqual(String(localized: "Built \(String(1964))"), "Built 1964")
    }

    func testPestsCoverApartmentAndStreetCalls() {
        XCTAssertTrue(Casa.isPest(type: "UNSANITARY CONDITION", descriptor: "PESTS"))
        XCTAssertTrue(Casa.isPest(type: "Rodent", descriptor: "Rat Sighting"))
        XCTAssertTrue(Casa.isPest(type: "Rodent", descriptor: "Mouse Sighting"))
        XCTAssertFalse(Casa.isPest(type: "Noise - Residential", descriptor: "Loud Music/Party"))
        XCTAssertFalse(Casa.isPest(type: "HEAT/HOT WATER", descriptor: "APARTMENT ONLY"),
                       "'APARTMENT' contains no pest word; 'RAT' must not match inside other words")
        XCTAssertFalse(Casa.isPest(type: "Street Light Condition", descriptor: "Street Light Out"))
    }

    func testSavedLookupsWorkOfflineAndKeepTheLastGoodPart() throws {
        // Owner 10/15: Your Crib shouldn't need a connection to show what you saw.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("casa-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let m = Casa.CrimeMonth(month: Date(timeIntervalSince1970: 1_780_000_000), felonies: 3, total: 9)
        Casa.Saved.put(Casa.Snapshot(bbl: "3019150068", calls: [call("Rodent", "Rat Sighting")], crime: [m],
                                     crimeThrough: Date(timeIntervalSince1970: 1_782_000_000), savedAt: Date()), at: url)
        // The next lookup reached 311 but not the NYPD: the chart stays.
        Casa.Saved.put(Casa.Snapshot(bbl: "3019150068", calls: [], savedAt: Date()), at: url)
        let s = try XCTUnwrap(Casa.Saved.get("3019150068", at: url))
        XCTAssertEqual(s.calls, [])
        XCTAssertEqual(s.crime, [m])
        XCTAssertNotNil(s.crimeThrough)
        for i in 0..<7 { Casa.Saved.put(Casa.Snapshot(bbl: "100000000\(i)", calls: [], savedAt: Date()), at: url) }
        XCTAssertEqual(Casa.Saved.all(at: url).count, Casa.Saved.keep, "only the newest buildings are kept")
        XCTAssertEqual(Casa.Saved.all(at: url).first?.bbl, "1000000006")
        XCTAssertNil(Casa.Saved.get("3019150068", at: url), "the oldest drops off")
    }

    func testBusyDataServiceIsRetriedButABadQueryIsNot() {
        // A stray 503 from NYC Open Data showed "Couldn't load 311 calls" (owner, 10/15).
        for s in [429, 500, 502, 503, 504] { XCTAssertTrue(Casa.retryable(s), "\(s)") }
        for s in [200, 400, 403, 404] { XCTAssertFalse(Casa.retryable(s), "\(s)") }
    }

    func testOnlyARealConnectionProblemReadsAsOffline() {
        // A cancelled refresh said "Offline" on Wi-Fi (owner, 10/17).
        XCTAssertEqual(Casa.failure(CancellationError()), .cancelled)
        XCTAssertEqual(Casa.failure(URLError(.cancelled)), .cancelled)
        for c in [URLError.Code.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed] {
            XCTAssertEqual(Casa.failure(URLError(c)), .offline, "\(c)")
        }
        for c in [URLError.Code.badServerResponse, .timedOut, .cannotParseResponse] {
            XCTAssertEqual(Casa.failure(URLError(c)), .server, "\(c)")
        }
        XCTAssertEqual(Casa.failure(DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: ""))), .server)
    }

    func testTypesReadInSentenceCase() {
        XCTAssertEqual(Casa.tidy("UNSANITARY CONDITION"), "Unsanitary condition")
        XCTAssertEqual(Casa.tidy("Noise - Residential"), "Noise - Residential", "mixed case stays as the City wrote it")
        XCTAssertEqual(call("HEAT/HOT WATER", "ENTIRE BUILDING").detail, "Entire building")
        XCTAssertFalse(call("Noise", status: "Closed").isOpen)
        XCTAssertTrue(call("Noise", status: "In Progress").isOpen)
    }

    func testTallyGroupsPestsAndSortsMostFirst() {
        let t = Casa.tally([call("UNSANITARY CONDITION", "PESTS"), call("Rodent", "Rat Sighting"),
                            call("Noise - Residential"), call("Noise - Residential"), call("Noise - Residential"),
                            call("HEAT/HOT WATER")])
        XCTAssertEqual(t.map(\.title), ["Noise - Residential", "Pests", "Heat/hot water"])
        XCTAssertEqual(t.map(\.count), [3, 2, 1])
    }

    func testPlaceShortensGeoSearchLabel() {
        let p = Casa.Place(label: "1919 MADISON AVENUE, New York, NY, USA", bbl: "1017480035", lat: 40.805, lng: -73.939)
        XCTAssertEqual(p.short, "1919 Madison Avenue, New York")
    }

    func testCrimeWindowIsSixMonthsWithZeros() throws {
        let newest = try XCTUnwrap(Casa.parseMonth("2026-06-30"))
        let window = Casa.lastSixMonths(endingWith: newest)
        XCTAssertEqual(window.map { String(Casa.soql($0).prefix(7)) },
                       ["2026-01", "2026-02", "2026-03", "2026-04", "2026-05", "2026-06"])
        let m = Casa.months([("2026-02-01T00:00:00.000", "FELONY", 5), ("2026-02-01T00:00:00.000", "MISDEMEANOR", 7),
                             ("2025-12-01T00:00:00.000", "FELONY", 99)], endingWith: newest)
        XCTAssertEqual(m.map(\.total), [0, 12, 0, 0, 0, 0], "a quiet month is a zero; a month outside the window is dropped")
        XCTAssertEqual(m.map(\.felonies), [0, 5, 0, 0, 0, 0])
        let jan = try XCTUnwrap(Casa.parseMonth("2026-03-31"))
        XCTAssertEqual(String(Casa.soql(Casa.lastSixMonths(endingWith: jan)[0]).prefix(7)), "2025-10",
                       "a window that crosses New Year reaches into last year (the historic file)")
    }

    func testCrimeKindsMatchTheServer() {
        XCTAssertEqual(CasaWatch.crimeKinds.map(\.key),
                       ["shootings", "robbery", "burglary", "assault", "theft", "car_theft", "weapons", "drugs", "vandalism", "harassment"],
                       "api_server.CASA_CRIME_KINDS and casa_alerts.CRIME_KINDS use these keys")
    }
}

/// Building chat's end-to-end encryption (owner, 2026-10-17).
final class ChatCryptoTests: XCTestCase {
    typealias Identity = Curve25519.KeyAgreement.PrivateKey

    func testMembersOpenAndOutsidersCannot() throws {
        let alice = Identity(), bob = Identity(), eve = Identity()
        let bbl = "3002840015"
        let s = try ChatCrypto.seal(Data("heat is out on 4".utf8), bbl: bbl, from: alice,
                                    to: ["a": alice.publicKey, "b": bob.publicKey])
        XCTAssertEqual(Set(s.keys.keys), ["a", "b"], "one wrapped key per member, the sender included")
        XCTAssertEqual(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: bob, senderKey: alice.publicKey), Data("heat is out on 4".utf8))
        XCTAssertEqual(try ChatCrypto.open(s, bbl: bbl, myID: "a", mine: alice, senderKey: alice.publicKey), Data("heat is out on 4".utf8))
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: bbl, myID: "e", mine: eve, senderKey: alice.publicKey), "not wrapped for a non-member")
        // Eve copies Bob's wrapped key: it still needs Bob's private key.
        var stolen = s.keys; stolen["e"] = s.keys["b"]
        XCTAssertThrowsError(try ChatCrypto.open(.init(salt: s.salt, ciphertext: s.ciphertext, keys: stolen), bbl: bbl, myID: "e", mine: eve, senderKey: alice.publicKey))
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: "1000010001", myID: "b", mine: bob, senderKey: alice.publicKey),
                             "a message is bound to its building")
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: bob, senderKey: eve.publicKey),
                             "a forged sender key fails")
    }

    func testCiphertextHidesTheText() throws {
        let a = Identity()
        let s = try ChatCrypto.seal(Data("the super is never here".utf8), bbl: "3002840015", from: a, to: ["a": a.publicKey])
        let blob = Data(base64Encoded: s.ciphertext)!
        XCTAssertNil(String(data: blob, encoding: .utf8).flatMap { $0.contains("super") ? $0 : nil })
        let t = try ChatCrypto.seal(Data("the super is never here".utf8), bbl: "3002840015", from: a, to: ["a": a.publicKey])
        XCTAssertNotEqual(s.ciphertext, t.ciphertext, "a fresh key per message")
    }

    // --- version 2: Curve25519 plus ML-KEM-768 (2026-12-28, db/0087) ----------

    private func newKEM() throws -> (seed: Data, publicKey: Data) {
        let seed = Data((0..<64).map { _ in UInt8.random(in: 0...255) })
        let b64 = try XCTUnwrap(ChatCrypto.kemPublicKeyBase64(seed: seed))
        return (seed, try XCTUnwrap(Data(base64Encoded: b64)))
    }

    func testAMemberWithAnMLKEMKeyGetsAQuantumSafeWrapAndNeedsBothKeys() throws {
        try XCTSkipUnless(ChatCrypto.hasKEM, "ML-KEM needs iOS 26")
        let alice = Identity(), bob = Identity(), carol = Identity()
        let bobKEM = try newKEM(), bbl = "3002840015", text = Data("heat is out on 4".utf8)
        XCTAssertEqual(bobKEM.publicKey.count, ChatCrypto.KEMSize.publicKey)
        // Bob published an ML-KEM key; Carol (an older build) did not.
        let s = try ChatCrypto.seal(text, bbl: bbl, from: alice, to: ["b": bob.publicKey, "c": carol.publicKey], kem: ["b": bobKEM.publicKey])
        let bobWrap = try XCTUnwrap(s.keys["b"]), carolWrap = try XCTUnwrap(s.keys["c"])
        XCTAssertTrue(bobWrap.hasPrefix("2."), "version 2 for the member with an ML-KEM key")
        XCTAssertEqual(Data(base64Encoded: String(bobWrap.dropFirst(2)))?.count, ChatCrypto.KEMSize.ciphertext + 60)
        XCTAssertNotNil(Data(base64Encoded: carolWrap), "still the version 1 wrap an older build can open")
        XCTAssertEqual(Data(base64Encoded: carolWrap)?.count, 60)
        XCTAssertEqual(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: bob, senderKey: alice.publicKey, kemSeed: bobKEM.seed), text)
        XCTAssertEqual(try ChatCrypto.open(s, bbl: bbl, myID: "c", mine: carol, senderKey: alice.publicKey), text)
        // Bob's Curve25519 key alone is not enough, nor is another ML-KEM seed.
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: bob, senderKey: alice.publicKey))
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: bob, senderKey: alice.publicKey, kemSeed: try newKEM().seed))
        // The ML-KEM seed without Bob's Curve25519 key is not enough either.
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: carol, senderKey: alice.publicKey, kemSeed: bobKEM.seed))
        // A version 2 wrap is still bound to its building and its sender.
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: "1000010001", myID: "b", mine: bob, senderKey: alice.publicKey, kemSeed: bobKEM.seed))
        XCTAssertThrowsError(try ChatCrypto.open(s, bbl: bbl, myID: "b", mine: bob, senderKey: carol.publicKey, kemSeed: bobKEM.seed))
    }

    func testAVersion2WrapCannotBeTamperedWithOrPassedOffAsVersion1() throws {
        try XCTSkipUnless(ChatCrypto.hasKEM, "ML-KEM needs iOS 26")
        let alice = Identity(), bob = Identity(), kem = try newKEM(), bbl = "3002840015"
        let s = try ChatCrypto.seal(Data("hello".utf8), bbl: bbl, from: alice, to: ["b": bob.publicKey], kem: ["b": kem.publicKey])
        var both = try XCTUnwrap(Data(base64Encoded: String(try XCTUnwrap(s.keys["b"]).dropFirst(2))))
        // The ML-KEM ciphertext stripped off, leaving a well-formed version 1 wrap: refused.
        let stripped = ChatCrypto.Sealed(salt: s.salt, ciphertext: s.ciphertext, keys: ["b": both.dropFirst(ChatCrypto.KEMSize.ciphertext).base64EncodedString()])
        XCTAssertThrowsError(try ChatCrypto.open(stripped, bbl: bbl, myID: "b", mine: bob, senderKey: alice.publicKey, kemSeed: kem.seed))
        // One flipped bit in the ML-KEM ciphertext: refused.
        both[100] ^= 1
        let tampered = ChatCrypto.Sealed(salt: s.salt, ciphertext: s.ciphertext, keys: ["b": "2." + both.base64EncodedString()])
        XCTAssertThrowsError(try ChatCrypto.open(tampered, bbl: bbl, myID: "b", mine: bob, senderKey: alice.publicKey, kemSeed: kem.seed))
        // A malformed published key falls back to version 1 instead of failing the send.
        let odd = try ChatCrypto.seal(Data("hello".utf8), bbl: bbl, from: alice, to: ["b": bob.publicKey], kem: ["b": Data([1, 2, 3])])
        XCTAssertEqual(Data(base64Encoded: try XCTUnwrap(odd.keys["b"]))?.count, 60)
    }

    func testOnlyA1184BytePublishedKeyCountsAsAnMLKEMKey() {
        XCTAssertNil(BuildingChat.kemKey(nil))
        XCTAssertNil(BuildingChat.kemKey("not base64!"))
        XCTAssertNil(BuildingChat.kemKey(Data(count: 32).base64EncodedString()))
        XCTAssertEqual(BuildingChat.kemKey(Data(count: 1184).base64EncodedString())?.count, 1184)
    }

    func testFilterRefusesSlursAndThreatsOnly() {
        XCTAssertTrue(ChatFilter.blocks("I'll kill you"))
        XCTAssertTrue(ChatFilter.blocks("you're a f-a-g? no: faggot"))
        XCTAssertFalse(ChatFilter.blocks("The boiler is broken again, call 311"))
        XCTAssertFalse(ChatFilter.blocks("Is the laundry room open on Sunday?"))
    }
}

/// Building chat layout + typing (owner, 2026-10-19; Instagram layout
/// 2026-10-23): runs, time lines, reactions, typing bubbles.
final class ChatLayoutTests: XCTestCase {
    private func msg(_ id: Int, _ sender: String, _ at: Date, text: String? = "hi") -> BuildingChat.Message {
        .init(id: id, sender: sender, name: sender.uppercased(), text: text, at: at, mine: false)
    }

    func testRunsStackASendersMessagesAndStampGapsAndDays() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 12))!
        let y = cal.date(byAdding: .day, value: -1, to: now)!
        let ms = [msg(1, "a", y), msg(2, "a", y.addingTimeInterval(60)),          // one run
                  msg(3, "a", y.addingTimeInterval(60 + 301)),                     // > 5 min: new run, no time line
                  msg(4, "b", y.addingTimeInterval(400)),                          // other sender
                  msg(5, "b", now),                                                // new day: time line
                  msg(6, "b", now.addingTimeInterval(3600))]                       // an hour's gap: time line
        let runs = ChatLayout.runs(ms, calendar: cal, now: now)
        XCTAssertEqual(runs.map { $0.messages.map(\.id) }, [[1, 2], [3], [4], [5], [6]])
        XCTAssertEqual(runs.map { $0.stamp != nil }, [true, false, false, true, true])
        XCTAssertTrue(runs[0].stamp!.hasPrefix("Yesterday "), runs[0].stamp!)
        XCTAssertTrue(runs[3].stamp!.hasPrefix("Today "), runs[3].stamp!)
    }

    func testOlderStampsNameTheWeekdayThenTheDate() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        let now = cal.date(from: DateComponents(year: 2026, month: 10, day: 19, hour: 12))!
        let wed = cal.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 22, minute: 7))!
        XCTAssertTrue(ChatLayout.stamp(wed, calendar: cal, now: now).hasPrefix("Thu"), "this week: the weekday")
        let sep = cal.date(from: DateComponents(year: 2026, month: 9, day: 22, hour: 3, minute: 35))!
        XCTAssertTrue(ChatLayout.stamp(sep, calendar: cal, now: now).contains("Sep 22 at"))
        let old = cal.date(from: DateComponents(year: 2025, month: 12, day: 30, hour: 9))!
        XCTAssertTrue(ChatLayout.stamp(old, calendar: cal, now: now).contains("2025"), "another year names the year")
    }

    /// Reactions are sealed messages too (2026-10-23): one emoji only, and an
    /// older build that only knows text + name still opens the payload.
    func testReactionsAreOneEmojiAndOlderBuildsStillReadThem() throws {
        for e in ["❤️", "😂", "👍", "🫶", "‼️"] { XCTAssertTrue(BuildingChat.isReaction(e), e) }
        for e in ["", "a", "1", "❤️❤️", "hi ❤️", "#"] { XCTAssertFalse(BuildingChat.isReaction(e), e) }
        let p = BuildingChat.Payload(t: "Reacted ❤️ to a message", n: "Maria", k: "react", to: 42, e: "❤️")
        struct Old: Decodable { let t: String; let n: String }
        let old = try JSONDecoder().decode(Old.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(old.t, "Reacted ❤️ to a message")
        let reply = BuildingChat.Payload(t: "Same here", n: "Devon", r: .init(id: 7, n: "Maria", t: "Heat's out"))
        XCTAssertEqual(try JSONDecoder().decode(Old.self, from: JSONEncoder().encode(reply)).t, "Same here")
        let plain = String(decoding: try JSONEncoder().encode(BuildingChat.Payload(t: "hi", n: "A")), as: UTF8.self)
        XCTAssertFalse(plain.contains("\"k\""), "plain text carries no reaction fields: \(plain)")
    }

    @MainActor func testDeleteForYouStaysOnThisPhone() {
        let bbl = "3999999999"
        UserDefaults.standard.removeObject(forKey: BuildingChat.hiddenKey(bbl))
        let chat = BuildingChat(bbl: bbl)
        chat.hideForMe(msg(9, "a", Date()))
        XCTAssertEqual(BuildingChat(bbl: bbl).hidden, [9], "hidden again on the next open")
        UserDefaults.standard.removeObject(forKey: BuildingChat.hiddenKey(bbl))
    }

    /// Reply to one line (owner, 2027-01-01): only a message of two or more
    /// lines with words in them offers its lines, a drag is read against
    /// where those lines sit, and the quote is that line alone.
    func testAMessageOfSeveralLinesOffersEachLine() {
        XCTAssertEqual(ChatLayout.answerable("Is 8 still good?\nCan I bring Jo?\nNeed a ride?"), ["Is 8 still good?", "Can I bring Jo?", "Need a ride?"])
        XCTAssertEqual(ChatLayout.answerable("One\n\n  Two  "), ["One", "", "Two"], "a blank line stays, so the bubble reads as typed")
        for one in ["Just one line", "One line\n", "\n\nOne line\n  ", ""] { XCTAssertEqual(ChatLayout.answerable(one), [], one) }
        XCTAssertEqual(ChatLayout.answerable(nil), [], "a message this phone can't read has no lines")
    }

    func testADragIsReadAgainstWhereTheLinesSit() {
        let frames: [ChatLayout.LineKey: CGRect] = [
            .init(message: 7, line: 0): CGRect(x: 50, y: 100, width: 200, height: 22),
            .init(message: 7, line: 1): CGRect(x: 50, y: 122, width: 160, height: 44),      // a wrapped line is taller
            .init(message: 7, line: 2): CGRect(x: 50, y: 166, width: 120, height: 22),
            .init(message: 9, line: 0): CGRect(x: 50, y: 300, width: 90, height: 22),
        ]
        XCTAssertEqual(ChatLayout.line(at: CGPoint(x: 60, y: 110), in: frames, message: 7), 0)
        XCTAssertEqual(ChatLayout.line(at: CGPoint(x: 240, y: 150), in: frames, message: 7), 1, "anywhere across the bubble, level with the line")
        XCTAssertEqual(ChatLayout.line(at: CGPoint(x: 60, y: 180), in: frames, message: 7), 2)
        XCTAssertNil(ChatLayout.line(at: CGPoint(x: 20, y: 110), in: frames, message: 7), "the avatar beside the bubble pulls the whole message")
        XCTAssertNil(ChatLayout.line(at: CGPoint(x: 300, y: 110), in: frames, message: 7), "so does the empty room to its right")
        XCTAssertNil(ChatLayout.line(at: CGPoint(x: 60, y: 110), in: frames, message: 3), "a message of one line has no lines to pull")
        XCTAssertEqual(ChatLayout.nearestLine(to: 40, in: frames, message: 7), 0, "above the bubble still means its first line")
        XCTAssertEqual(ChatLayout.nearestLine(to: 140, in: frames, message: 7), 1)
        XCTAssertEqual(ChatLayout.nearestLine(to: 900, in: frames, message: 7), 2, "and below it the last, never another message's")
        XCTAssertEqual(ChatLayout.linePull(-30), 0)
        XCTAssertEqual(ChatLayout.linePull(1000), ChatLayout.pullMax)
        XCTAssertGreaterThan(ChatLayout.linePull(80), ChatLayout.replyAt, "a short pull is enough to reply")
    }

    func testAReplyToOneLineQuotesThatLineAlone() {
        let text = "Is the heat back for everyone?\n  Did the super come by?\nShould we still call 311?"
        XCTAssertEqual(BuildingChat.quoted(text, line: "Did the super come by?"), "Did the super come by?")
        XCTAssertEqual(BuildingChat.quoted(text, line: nil), text, "no line picked quotes the whole message")
        XCTAssertEqual(BuildingChat.quoted(text, line: "Something nobody wrote"), text, "a line the message does not have is never quoted")
        XCTAssertEqual(BuildingChat.quoted(text, line: ""), text)
    }

    func testThePulledLineStretchesFromWhereItStarted() {
        let r = CGRect(x: 0, y: 0, width: 120, height: 24)
        XCTAssertEqual(LineBlob(pull: 0).path(in: r).boundingRect, r, "at rest it is just the line's pill")
        let out = LineBlob(pull: 100).path(in: r).boundingRect
        XCTAssertEqual(out.maxX, 220, accuracy: 0.5, "the pill rides out with the finger")
        XCTAssertLessThan(out.minX, 60, "and stays joined to a dot near where it was")
        XCTAssertEqual(out.height, 24, accuracy: 0.5, "without growing taller than the line")
    }

    // The chat's type follows the phone's text size (owner, 2027-01-01).
    func testTextGrowsAndShrinksWithThePhonesTextSize() {
        XCTAssertEqual(TextSize.points(17, at: .large), 17, "the default setting changes nothing")
        XCTAssertEqual(TextSize.points(17, at: .extraSmall), 14, "Apple's Body at the smallest setting")
        XCTAssertEqual(TextSize.points(17, at: .extraExtraExtraLarge), 23)
        XCTAssertEqual(TextSize.points(17, at: .accessibilityExtraExtraExtraLarge), 53, "and at the largest accessibility setting")
        let all: [UIContentSizeCategory] = [.extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
                                            .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
                                            .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge]
        let sizes = all.map { TextSize.points(17, at: $0) }
        XCTAssertEqual(sizes, sizes.sorted(), "each step up is no smaller than the one before")
        XCTAssertEqual(Set(sizes).count, sizes.count, "and every step is a different size")
    }

    func testThingsInAFixedSpaceStopGrowing() {
        // Initials in a circle, an icon in a button: bigger, but only so far.
        XCTAssertEqual(TextSize.points(11, at: .accessibilityExtraExtraExtraLarge, upTo: 1.6), 18)
        XCTAssertEqual(TextSize.points(11, at: .large, upTo: 1.6), 11)
        XCTAssertEqual(TextSize.points(11, at: .extraSmall, upTo: 1.6), 9, "a cap never stops text getting smaller")
    }

    // The chat's own colours (owner picked "ink", 2027-01-02).
    func testTheChatsColoursAreReadableInLightAndDark() {
        let t = ChatTheme.current
        XCTAssertEqual(t.id, "ink")
        for dark in [false, true] {
            func hex(_ tone: ChatTheme.Tone) -> UInt32 { dark ? tone.dark : tone.light }
            let pairs: [(String, ChatTheme.Tone, ChatTheme.Tone)] = [
                ("your text, top of the bubble", t.mineText, t.mineTop), ("your text, bottom of the bubble", t.mineText, t.mineBottom),
                ("a neighbor's text", t.theirsText, t.theirs), ("Send's arrow", t.onAccent, t.accent),
                ("the accent on the room", t.accentInk, t.room), ("the accent on a bubble", t.accentInk, t.theirs),
                ("names and times on the room", t.soft, t.room), ("the unreadable-message note on a bubble", t.soft, t.theirs)]
            for (what, a, b) in pairs {
                XCTAssertGreaterThanOrEqual(ChatTheme.contrast(hex(a), hex(b)), 4.5, "\(dark ? "dark" : "light"): \(what)")
            }
        }
        XCTAssertEqual(ChatTheme.contrast(0x000000, 0xFFFFFF), 21, accuracy: 0.01)
    }

    func testInitialsAndTypingLine() {
        XCTAssertEqual(ChatLayout.initials("Maria, 4B"), "M4")
        XCTAssertEqual(ChatLayout.initials("devon"), "D")
        XCTAssertEqual(ChatLayout.initials("  "), "•")
        XCTAssertEqual(ChatLayout.typingLine(["Maria"]), "Maria is typing…")
        XCTAssertEqual(ChatLayout.typingLine(["Maria", "Devon"]), "Maria and Devon are typing…")
        XCTAssertEqual(ChatLayout.typingLine(["a", "b", "c"]), "3 neighbors are typing…")
    }

    func testABrowserSentMessageNamesItsDeviceKey() {
        XCTAssertEqual(BuildingChat.senderKeyID(sender: "ABC", device: nil), "abc", "phone key = account id")
        XCTAssertEqual(BuildingChat.senderKeyID(sender: "ABC", device: "0123456789abcdef"), "abc:0123456789abcdef")
    }

    @MainActor func testTypingShowsThenExpiresAndStops() {
        let chat = BuildingChat(bbl: "3001497503")
        let t0 = Date()
        chat.startedTyping("x", at: t0)
        XCTAssertEqual(chat.typing, ["A neighbor"], "an unknown sender reads as a neighbor")
        chat.stoppedTyping("x")
        XCTAssertTrue(chat.typing.isEmpty, "a stop clears the bubble at once")
        chat.startedTyping("x", at: t0.addingTimeInterval(-BuildingChat.typingShownFor - 1))
        chat.startedTyping("y", at: t0)
        XCTAssertEqual(chat.typing.count, 1, "a bubble older than the window is gone")
    }
}

/// Your Crib remembers the alert on the phone so "Turn on alerts" never
/// flashes for someone who has them on (owner, 2026-10-20); signing out
/// forgets it.
@MainActor
final class CasaWatchMemoryTests: XCTestCase {
    func testSigningOutForgetsTheSavedAlert() async {
        UserDefaults.standard.set(try! JSONEncoder().encode(CasaWatch.Watch(bbl: "1", address: "x", crime_kinds: [])), forKey: "casa.watch")
        await CasaWatch.shared.load(token: nil)
        XCTAssertNil(CasaWatch.shared.watch)
        XCTAssertTrue(CasaWatch.shared.known, "signed out, we know there's no alert")
        XCTAssertNil(UserDefaults.standard.data(forKey: "casa.watch"), "and the phone's copy is gone")
    }
}

/// Your Crib's list of each NYPD report (owner, 2026-11-06). Same rules as
/// casa_alerts.crime_reports, so the app lists what the alert counted.
final class CasaReportTests: XCTestCase {
    func testDetailsReadLikeEnglish() {
        XCTAssertEqual(Casa.reportDetail(kind: "burglary", ofns: "BURGLARY", pd: "BURGLARY,RESIDENCE,UNKNOWN TIM"), "residence")
        XCTAssertEqual(Casa.reportDetail(kind: "burglary", ofns: "BURGLARY", pd: "BURGLARY,TRUCK DAY"), "truck")
        XCTAssertEqual(Casa.reportDetail(kind: "robbery", ofns: "ROBBERY", pd: "ROBBERY,BEGIN AS SHOPLIFTING"), "begin as shoplifting")
        XCTAssertEqual(Casa.reportDetail(kind: "theft", ofns: "PETIT LARCENY", pd: "LARCENY,PETIT OF BICYCLE"), "bicycle")
        XCTAssertEqual(Casa.reportDetail(kind: "assault", ofns: "FELONY ASSAULT", pd: "ASSAULT 2,1,UNCLASSIFIED"), "felony")
        XCTAssertEqual(Casa.reportDetail(kind: "harassment", ofns: "HARRASSMENT 2", pd: "HARASSMENT,SUBD 3"), "")
    }

    func testCompassAndDistance() {
        XCTAssertEqual(Casa.compass(40.0, -74.0, 40.01, -74.0), "N")
        XCTAssertEqual(Casa.compass(40.0, -74.0, 39.99, -73.99), "SE")
        XCTAssertEqual(Casa.metres(40.0, -74.0, 40.01, -74.0), 1112, accuracy: 3)
    }

    func testRowTitleAndLine() {
        let r = Casa.CrimeReport(id: "1", kind: "robbery", detail: "personal electronic device", day: "2026-08-14", time: "20:00",
                                 place: "street", metres: 640, dir: "S", attempted: true)
        XCTAssertEqual(r.title, "Robbery — personal electronic device (attempted)")
        XCTAssertTrue(r.sub.hasPrefix("Aug 14 · "), r.sub)
        XCTAssertTrue(r.sub.hasSuffix(" · street · 0.4\u{00a0}mi\u{00a0}S"), r.sub)
    }

    /// The crime alert's button and notification land on the list (owner,
    /// 2026-11-06); other Your Crib links still open the top of the tab.
    func testCrimeLinksOpenTheList() {
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/casa/?bbl=1010330001&src=casa_crime#crime-list")!), .casaCrime)
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/casa/?bbl=1010330001&src=casa_crime")!), .casaCrime)
        XCTAssertEqual(DeepLink(URL(string: "findacrib://casa/crime")!), .casaCrime)
        XCTAssertEqual(DeepLink(URL(string: "https://findacrib.com/casa/?bbl=1010330001&src=casa_alert")!), .casa, "a 311 alert is not a crime alert")
        XCTAssertEqual(DeepLink(DeepLink.casaCrime.url), .casaCrime)
        XCTAssertEqual(DeepLink(DeepLink.casaCrime.webURL), .casaCrime)
    }

    func testYourCribReloadsAfterThreeHours() {
        let t = Date()
        XCTAssertFalse(CasaView.isStale(nil, now: t), "nothing loaded yet: the first load handles it")
        XCTAssertFalse(CasaView.isStale(t.addingTimeInterval(-3600), now: t))
        XCTAssertTrue(CasaView.isStale(t.addingTimeInterval(-4 * 3600), now: t))
    }

    func testListWindowIsTheNewestRelease() {
        let newest = Casa.parseMonth("2026-09-30")!
        XCTAssertEqual(Casa.soql(Casa.reportWindowStart(endingWith: newest)).prefix(10), "2026-07-01", "Jul 1 – Sep 30, as the alert says")
    }
}
