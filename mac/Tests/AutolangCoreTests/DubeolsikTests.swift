import XCTest
@testable import AutolangCore

final class DubeolsikTests: XCTestCase {
    let cases: [(String, String)] = [
        ("dkssud", "안녕"), ("gksrmf", "한글"), ("rkskek", "가나다"), ("dkssudgktpdy", "안녕하세요"),
        ("rhk", "과"), ("fkdlsh", "라이노"), ("qkqh", "바보"), ("ekfr", "닭"), ("ekfrk", "달가"),
        ("Rkxlr", "까틱"), ("hello", "ㅗ디ㅣㅐ"),
    ]

    func testToHangul() {
        for (keys, hangul) in cases { XCTAssertEqual(Dubeolsik.toHangul(keys), hangul, keys) }
    }

    func testRoundTrip() {
        for (_, hangul) in cases { XCTAssertEqual(Dubeolsik.toHangul(Dubeolsik.toKeys(hangul)), hangul, hangul) }
    }

    func testPassthrough() {
        XCTAssertEqual(Dubeolsik.toHangul("dkssud 123!"), "안녕 123!")
    }

    func testUnstickShiftLowersUppercaseHeldAfterAShiftKey() {
        // 쌍자음(R, T, E ...) 뒤에 Shift가 눌린 채 이어 친 글자
        let cases = [("soRJ", "soRj"), ("goTDj", "goTdj"), ("EKfk", "Ekfk"), ("slRJdi", "slRjdi"), ("wlsWK", "wlsWk"),
                     ("RJwu", "Rjwu")]
        for (stuck, released) in cases {
            XCTAssertEqual(Dubeolsik.unstickShift(stuck), released, stuck)
            XCTAssertEqual(Dubeolsik.toHangul(stuck), Dubeolsik.toHangul(released), stuck)  // 한글로 읽는 결과는 같음
        }
    }

    func testUnstickShiftOnlyTouchesTheRunThatStartsWithAShiftKey() {
        XCTAssertEqual(Dubeolsik.unstickShift("RJdK"), "RjdK")  // d가 이어짐을 끊음
        for keys in ["JSON", "GitHub", "useState", "sorj", "soRj", "Reactrk", "dkssud", ""] {
            XCTAssertEqual(Dubeolsik.unstickShift(keys), keys, keys)
        }
    }

    func testUnstickShiftLeavesTokensWithoutLowercaseAlone() {
        for keys in ["TLS", "TODO", "RJ", "REST", "RHAI"] { XCTAssertEqual(Dubeolsik.unstickShift(keys), keys, keys) }
    }
}
