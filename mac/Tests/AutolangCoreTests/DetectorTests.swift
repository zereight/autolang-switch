import XCTest
@testable import AutolangCore

/// ../models/detector.json이 있을 때만 돌림 (scripts/train.py로 만듦)
final class DetectorTests: XCTestCase {
    static let modelURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("../../../models/detector.json").standardized

    func detector() throws -> Detector {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: Self.modelURL.path), "run scripts/train.py first")
        return try Detector(contentsOf: Self.modelURL)
    }

    func testFollowsCurrentMode() throws {
        let det = try detector()
        for keys in ["zz", "gg", "bb"] {
            XCTAssertEqual(det.predict(keys, mode: .en).intended, .en, keys)
            XCTAssertEqual(det.predict(keys, mode: .ko).intended, .ko, keys)
        }
        for keys in ["typesafe", "jev", "kubectl", "cd"] { XCTAssertFalse(det.predict(keys, mode: .en).shouldSwitch, keys) }
        for keys in ["dkssud", "gksrmf", "rkatkgkqslek"] { XCTAssertEqual(det.predict(keys, mode: .en).text, Dubeolsik.toHangul(keys)) }
        for keys in ["typesafe", "hello"] { XCTAssertEqual(det.predict(keys, mode: .ko).text, keys) }
    }

    func testShiftHeldAfterADoubleConsonantStillSwitches() throws {
        // 쌍자음 뒤에 Shift가 눌린 채 이어 치면 J, DJ 같은 대문자가 나옴. 대문자 약어로 보고 영어로 두면 안 됨
        let det = try detector()
        for keys in ["goTDj", "EKfk", "wlsWK", "slRJdi"] {
            XCTAssertEqual(det.predict(keys, mode: .en).intended, .ko, keys)
            XCTAssertEqual(det.predict(keys, mode: .ko).intended, .ko, keys)
        }
        for keys in ["TLS", "TODO", "REST", "JSON", "GitHub"] {
            XCTAssertEqual(det.predict(keys, mode: .en).intended, .en, keys)
        }
    }

    func testLatency() throws {
        let det = try detector()
        let words = ["dkssudgktpdy", "typesafe", "rkatkgkqslek", "localhost", "zz", "gksrmf"]
        let start = Date()
        let rounds = 2000
        for _ in 0..<rounds { for w in words { _ = det.predict(w, mode: .en) } }
        let perCall = Date().timeIntervalSince(start) / Double(rounds * words.count) * 1e6
        print("predict: \(String(format: "%.1f", perCall)) us per call")
        XCTAssertLessThan(perCall, 5000)
    }
}
