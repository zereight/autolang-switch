import XCTest
@testable import AutolangCore

final class UsageStatsTests: XCTestCase {
    func testConversionCountsWordAndSavedKeys() {
        var s = UsageStats()
        s.recordConversion(wordKeys: 6, today: "2026-12-13")
        XCTAssertEqual(s.converted, 1)
        XCTAssertEqual(s.dayConverted, 1)
        XCTAssertEqual(s.savedKeys, 13) // 지우기 6 + 한/영 1 + 다시 치기 6
        XCTAssertEqual(s.since, "2026-12-13")
    }

    func testRevertTakesTheConversionBack() {
        var s = UsageStats()
        s.recordConversion(wordKeys: 4, today: "2026-12-13")
        s.recordConversion(wordKeys: 2, today: "2026-12-13")
        s.recordRevert(wordKeys: 2, today: "2026-12-13")
        XCTAssertEqual(s.converted, 1)
        XCTAssertEqual(s.reverted, 1)
        XCTAssertEqual(s.savedKeys, 9)
    }

    func testRevertNeverGoesBelowZero() {
        var s = UsageStats()
        s.recordRevert(wordKeys: 5, today: "2026-12-13")
        XCTAssertEqual(s.converted, 0)
        XCTAssertEqual(s.savedKeys, 0)
        XCTAssertEqual(s.reverted, 1)
    }

    func testDayCountStartsOverOnANewDayAndTotalStays() {
        var s = UsageStats()
        s.recordConversion(wordKeys: 3, today: "2026-12-13")
        s.recordConversion(wordKeys: 3, today: "2026-12-13")
        XCTAssertEqual(s.dayConverted(today: "2026-12-14"), 0)
        s.recordConversion(wordKeys: 3, today: "2026-12-14")
        XCTAssertEqual(s.dayConverted, 1)
        XCTAssertEqual(s.converted, 3)
        XCTAssertEqual(s.since, "2026-12-13")
    }

    func testFixCountsOnlyFixes() {
        var s = UsageStats()
        s.recordFix(today: "2026-12-13")
        XCTAssertEqual(s.fixed, 1)
        XCTAssertEqual(s.converted, 0)
    }

    func testSavedTimeText() {
        var s = UsageStats()
        XCTAssertEqual(s.savedTimeText, "1분 미만")
        s.savedKeys = 3600 // 720초 = 12분
        XCTAssertEqual(s.savedTimeText, "약 12분")
        s.savedKeys = 18000 // 60분
        XCTAssertEqual(s.savedTimeText, "약 1시간")
        s.savedKeys = 55500 // 185분
        XCTAssertEqual(s.savedTimeText, "약 3시간 5분")
    }

    func testDictionaryRoundTripAndBadValues() {
        var s = UsageStats()
        s.recordConversion(wordKeys: 6, today: "2026-12-13")
        s.recordFix(today: "2026-12-13")
        XCTAssertEqual(UsageStats(dictionary: s.dictionary), s)
        let bad = UsageStats(dictionary: ["converted": -4, "savedKeys": "x"])
        XCTAssertEqual(bad, UsageStats())
    }

    func testSessionReportsKeysOfTheWordItJustConverted() {
        let session = Session(mode: .en) { keys, mode in
            Prediction(keys: keys, mode: mode, hangul: Dubeolsik.toHangul(keys), pKo: 1, intended: .ko)
        }
        XCTAssertNil(session.convertedKeyCount)
        "dkssud".forEach { _ = session.handle(.letter($0)) }
        _ = session.handle(.boundary(" "))
        XCTAssertEqual(session.convertedKeyCount, 6)
        _ = session.toggle() // 되돌림
        XCTAssertNil(session.convertedKeyCount)
    }
}
