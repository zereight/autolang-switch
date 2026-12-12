import XCTest
@testable import AutolangCore

/// 치는 중 바꾸기 (Session.typingSwitch)
final class TypingSwitchTests: XCTestCase {
    /// 단어 끝 판정: dkssud(안녕)는 한국어, hello는 영어, dkssyd(오타)는 반반, 그 밖은 친 모드
    static func decide(_ keys: String, _ mode: InputMode) -> Prediction {
        let pKo: Double
        switch keys {
        case "dkssud": pKo = 1
        case "hello": pKo = 0
        case "dkssyd", "dks": pKo = 0.5
        default: pKo = mode == .ko ? 1 : 0
        }
        let intended: InputMode = pKo >= 0.8 ? .ko : 1 - pKo >= 0.8 ? .en : mode
        return Prediction(keys: keys, mode: mode, hangul: Dubeolsik.toHangul(keys), pKo: pKo, intended: intended)
    }

    /// 앞부분 판정: 영문 모드에서 dks로 시작하면 한국어, 한글 모드에서 hel로 시작하면 영어, 그 밖은 모름
    static func prefix(_ keys: String, _ mode: InputMode) -> Double? {
        if mode == .en && keys.hasPrefix("dks") { return 1 }
        if mode == .ko && (keys.hasPrefix("hel") || keys.hasPrefix("mmm") || keys.hasPrefix("ddd")) { return 0 }
        if mode == .en && keys.hasPrefix("githubd") { return 1 }
        return 0.5
    }

    func session(_ mode: InputMode, lexicon: Lexicon? = nil, on: Bool = true) -> Session {
        let s = Session(mode: mode, lexicon: lexicon, prefixPKo: Self.prefix, decide: Self.decide)
        s.typingSwitch = on
        return s
    }

    func testSwitchesWhileTypingAndKeepsGoingInTheNewMode() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dk")
        XCTAssertEqual(f.text, "dk")
        f.type(s, "s")
        XCTAssertEqual(f.text, "안")
        XCTAssertEqual(s.mode, .ko)
        f.type(s, "sud ")
        XCTAssertEqual(f.text, "안녕 ")
        XCTAssertEqual(s.mode, .ko)
        XCTAssertEqual(s.typingSwitchCount, 1)
    }

    func testKoreanModeSwitchesToEnglishWhileTyping() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "hel")
        XCTAssertEqual(f.text, "hel")
        f.type(s, "lo ")
        XCTAssertEqual(f.text, "hello ")
        XCTAssertEqual(s.mode, .en)
    }

    func testTypoAfterSwitchStaysSwitched() {
        // dkssyd는 단어 끝 판정이 반반이라 되돌리지 않음 (처음 언어일 확률 0.5 < 0.8)
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssyd ")
        XCTAssertEqual(f.text, "안뇽 ")
        XCTAssertEqual(s.mode, .ko)
    }

    func testRevertsWhenWordEndIsSureOfTheTypedLanguage() {
        // dksxx: 앞부분은 한국어로 봤지만 단어 끝 판정은 영어를 확신함 -> 처음 모습으로 되돌림
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dksxx")
        XCTAssertEqual(f.text, "안ㅌㅌ")
        f.type(s, " ")
        XCTAssertEqual(f.text, "dksxx ")
        XCTAssertEqual(s.mode, .en)
    }

    func testSwitchOnTheLastLetterFollowsTheWordEndDecision() {
        // dks에서 바뀌고 곧바로 단어가 끝남: 오타로 볼 근거가 없으니 평소 판정(반반 -> 그대로)을 따라 되돌림
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dks")
        XCTAssertEqual(f.text, "안")
        f.type(s, " ")
        XCTAssertEqual(f.text, "dks ")
        XCTAssertEqual(s.mode, .en)
    }

    func testFixLastRightAfterTheWordUndoesAndRemembers() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssyd ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "dkssyd ")
        XCTAssertEqual(s.mode, .en)
        f.type(s, "dkssyd ")
        XCTAssertEqual(f.text, "dkssyd dkssyd ")
    }

    func testToggleWhileTypingUndoesWithoutRemembering() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkss")
        XCTAssertEqual(f.text, "안ㄴ")
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "dkss")
        f.type(s, "yd ")
        XCTAssertEqual(f.text, "dkssyd ")
        XCTAssertEqual(s.learnedCount, 0)
    }

    func testToggleTwiceRightAfterTheWordRedoes() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssyd ")
        let switched = f.text
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "dkssyd ")
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, switched)
        XCTAssertEqual(s.mode, .ko)
        XCTAssertEqual(s.learnedCount, 0)
    }

    func testFixLastWhileTypingUndoesAndRemembers() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkss")
        XCTAssertEqual(f.text, "안ㄴ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "dkss")
        f.type(s, "yd ")
        XCTAssertEqual(f.text, "dkssyd ")
        // 기억했으므로 같은 단어는 다시 바꾸지 않음
        f.type(s, "dkssyd ")
        XCTAssertEqual(f.text, "dkssyd dkssyd ")
    }

    func testOffByDefaultAndWhenTurnedOff() {
        let s = session(.en, on: false)
        var f = FakeField()
        f.type(s, "dkss")
        XCTAssertEqual(f.text, "dkss")
        f.type(s, "ud ")
        XCTAssertEqual(f.text, "안녕 ")
        XCTAssertFalse(Session(mode: .en, decide: Self.decide).typingSwitch)
    }

    func testEnglishStemWithPartialParticleWaitsForWordEnd() {
        // githubd는 github + 에(dp)의 앞부분이라 영문 모드에서 치는 중에 바꾸지 않음
        let lex = Lexicon(english: ["github"], chat: [], tailKeys: ["dp", "fh"])
        let s = session(.en, lexicon: lex)
        var f = FakeField()
        f.type(s, "githubd")
        XCTAssertEqual(f.text, "githubd")
        f.type(s, "p ")
        XCTAssertEqual(f.text, "github에 ")
    }

    func testChatJamoShapesWaitForWordEnd() {
        // ㅡㅡㅡ(반복), ㅇㅇㅇ(낱자음만)은 앞부분 판정이 영어여도 치는 중에 바꾸지 않음
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "mmmm ddd ")
        XCTAssertEqual(f.text, "ㅡㅡㅡㅡ ㅇㅇㅇ ")
        XCTAssertEqual(s.typingSwitchCount, 0)
    }

    func testSwitchedWordFollowedByJoinerStartsACompound() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "hello.")
        XCTAssertEqual(f.text, "hello.")
        f.type(s, "com ")
        XCTAssertEqual(f.text, "hello.com ")
    }

    func testDetectorWithoutPrefixTreeNeverSwitchesWhileTyping() {
        let s = Session(mode: .en, decide: Self.decide)
        s.typingSwitch = true
        var f = FakeField()
        f.type(s, "dkss")
        XCTAssertEqual(f.text, "dkss")
    }
}
