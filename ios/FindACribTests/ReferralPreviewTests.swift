import XCTest
@testable import FindACrib

/// The referral preview's loop (ReferralPreview.swift): where the passes are
/// at each moment. The drawing follows these numbers, so they are what a
/// test can hold still.
final class ReferralPreviewTests: XCTestCase {
    func testTheLoopOpensOnTwoPassesApart() {
        let m = ReferralMoment(0.1)
        XCTAssertEqual(m.spread, 1, accuracy: 0.001)
        XCTAssertEqual(m.flip, 0, accuracy: 0.001)
        XCTAssertEqual(m.faces, 1, accuracy: 0.001)
        XCTAssertFalse(m.shared)
        XCTAssertEqual(m.turn, 0, accuracy: 0.001)
    }

    func testTheSharedPassLiesFlatInTheSecondHalf() {
        let m = ReferralMoment(0.72)
        XCTAssertEqual(m.spread, 0, accuracy: 0.001)
        XCTAssertEqual(m.flip, 1, accuracy: 0.001)
        XCTAssertTrue(m.shared)
        XCTAssertEqual(m.turn, 0, accuracy: 0.001)
    }

    /// The faces give way to the key seal before the paper starts to turn,
    /// so a face is never seen upside down or mid-turn.
    func testFacesAreGoneBeforeThePaperTurns() {
        for p in stride(from: 0.0, to: 1.0, by: 0.005) {
            let m = ReferralMoment(p)
            if m.flip > 0.001 && m.flip < 0.999 { XCTAssertEqual(m.faces, 0, accuracy: 0.001, "at \(p)") }
        }
    }

    /// The passes only turn over once one lies on the other.
    func testThePaperOnlyTurnsWhileThePassesAreStacked() {
        for p in stride(from: 0.0, to: 1.0, by: 0.005) {
            let m = ReferralMoment(p)
            if m.flip > 0.001 && m.flip < 0.999 { XCTAssertEqual(m.spread, 0, accuracy: 0.001, "at \(p)") }
        }
    }

    func testEveryValueStaysInRangeAndThePaperNeverTurnsPastItsEdge() {
        for p in stride(from: 0.0, to: 1.0, by: 0.002) {
            let m = ReferralMoment(p)
            for v in [m.spread, m.flip, m.faces] { XCTAssertTrue((-0.0001...1.0001).contains(v), "\(v) at \(p)") }
            XCTAssertLessThanOrEqual(abs(m.turn), 90.0001, "at \(p)")
        }
    }

    /// The end of one turn is the start of the next: no jump where it loops.
    func testTheLoopJoinsUpWithItself() {
        let end = ReferralMoment(0.9999), start = ReferralMoment(0)
        XCTAssertEqual(end.spread, start.spread, accuracy: 0.01)
        XCTAssertEqual(end.flip, start.flip, accuracy: 0.01)
        XCTAssertEqual(end.faces, start.faces, accuracy: 0.01)
        XCTAssertEqual(ReferralMoment(3.1), ReferralMoment(0.1))
    }

    func testEaseRunsFromNoughtToOne() {
        XCTAssertEqual(ReferralMoment.ease(0.1, 0.2, 0.4), 0)
        XCTAssertEqual(ReferralMoment.ease(0.3, 0.2, 0.4), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ReferralMoment.ease(0.9, 0.2, 0.4), 1)
    }
}
