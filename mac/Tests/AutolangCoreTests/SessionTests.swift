import XCTest
@testable import AutolangCore

/// 키 반응을 실제 입력칸처럼 적용해 보는 가짜 입력칸
struct FakeField {
    var text = ""

    mutating func apply(_ edit: Edit) {
        text.removeLast(min(edit.delete, text.count))
        text += edit.insert
    }

    mutating func feed(_ session: Session, _ input: KeyInput) {
        let r = session.handle(input)
        if let e = r.edit { apply(e) }
        if !r.swallow || r.repost {
            switch input {
            case .letter(let ch): text.append(ch)
            case .backspace: if !text.isEmpty { text.removeLast() }
            case .boundary(let s): text += s
            case .other: break
            }
        }
    }

    mutating func type(_ session: Session, _ s: String) {
        for ch in s {
            switch ch {
            case " ", ".", ",", "\n", "/", "-", "_": feed(session, .boundary(String(ch)))
            case "<": feed(session, .backspace)
            default: feed(session, .letter(ch))
            }
        }
    }
}

final class SessionTests: XCTestCase {
    /// 판정기 대신 쓰는 고정 사전: 이 단어들만 반대 언어로 봄
    static func fakeDecide(_ keys: String, _ mode: InputMode) -> Prediction {
        let korean: Set<String> = ["dkssud", "gksrmf", "rkatkgkqslek"]
        let english: Set<String> = ["hello", "typesafe"]
        let intended: InputMode = korean.contains(keys) ? .ko : english.contains(keys) ? .en : mode
        return Prediction(keys: keys, mode: mode, hangul: Dubeolsik.toHangul(keys), pKo: intended == .ko ? 1 : 0,
                          intended: intended)
    }

    func session(_ mode: InputMode) -> Session { Session(mode: mode, decide: Self.fakeDecide) }

    func testKoreanModeComposesAsYouType() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "dkssud")
        XCTAssertEqual(f.text, "안녕")
        f.type(s, "<")
        XCTAssertEqual(f.text, "안녀")
        f.type(s, "d ")
        XCTAssertEqual(f.text, "안녕 ")
    }

    func testConvertsWrongModeWordAtBoundaryAndSwitchesMode() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "hello dkssud ")
        XCTAssertEqual(f.text, "hello 안녕 ")
        XCTAssertEqual(s.mode, .ko)
        f.type(s, "gksrmf typesafe.")
        XCTAssertEqual(f.text, "hello 안녕 한글 typesafe.")
        XCTAssertEqual(s.mode, .en)
    }

    func testUnknownWordsStayInCurrentMode() {
        var f = FakeField()
        let ko = session(.ko)
        f.type(ko, "zz ")
        XCTAssertEqual(f.text, "ㅋㅋ ")
        var g = FakeField()
        let en = session(.en)
        g.type(en, "zz ")
        XCTAssertEqual(g.text, "zz ")
    }

    func testToggleRightAfterConversionUndoesWithoutRemembering() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssud ")
        XCTAssertEqual(f.text, "안녕 ")
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "dkssud ")
        XCTAssertEqual(s.mode, .en)
        XCTAssertEqual(s.learnedCount, 0)
        // 한/영 키는 다음 단어를 반대 언어로 치려고 누르는 일이 많아서 기억하지 않음: 같은 단어는 다시 바꿈
        f.type(s, "dkssud ")
        XCTAssertEqual(f.text, "dkssud 안녕 ")
    }

    func testToggleTwiceRightAfterConversionRedoesIt() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssud ")
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "dkssud ")
        // 되돌린 직후 한/영 키를 또 누르면 되돌리기를 취소함
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "안녕 ")
        XCTAssertEqual(s.mode, .ko)
        XCTAssertEqual(s.learnedCount, 0)
        // 세 번째는 다시 되돌림
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "dkssud ")
        XCTAssertEqual(s.mode, .en)
    }

    func testThirdRevertOfTheSameWordRemembersIt() {
        let s = session(.en)
        var f = FakeField()
        for n in 1...3 {
            f = FakeField()
            f.type(s, "dkssud ")
            XCTAssertEqual(f.text, "안녕 ")
            if let e = s.toggle() { f.apply(e) }
            XCTAssertEqual(f.text, "dkssud ")
            XCTAssertEqual(s.learnedByRevert, n == 3)
            XCTAssertEqual(s.learnedCount, n == 3 ? 1 : 0)
        }
        XCTAssertEqual(s.revertCounts, [:])
        XCTAssertEqual(s.learnedWords.map(\.typed), ["dkssud"])
        // 기억한 뒤에는 바꾸지 않음
        f = FakeField()
        f.type(s, "dkssud ")
        XCTAssertEqual(f.text, "dkssud ")
        XCTAssertFalse(s.learnedByRevert)
        // 잊으면 다시 바꾸고, 횟수도 처음부터 셈
        s.forget(s.learnedWords[0])
        f = FakeField()
        f.type(s, "dkssud ")
        XCTAssertEqual(f.text, "안녕 ")
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(s.revertCounts, [Session.keepKey("dkssud", .en): 1])
    }

    func testRedoTakesTheRevertCountBack() {
        let s = session(.en)
        var f = FakeField()
        s.revertCounts = [Session.keepKey("dkssud", .en): 2]
        f.type(s, "dkssud ")
        if let e = s.toggle() { f.apply(e) }  // 세 번째 되돌리기: 기억함
        XCTAssertEqual(s.learnedCount, 1)
        XCTAssertTrue(s.learnedByRevert)
        if let e = s.toggle() { f.apply(e) }  // 바로 취소: 기억도 횟수도 되돌림
        XCTAssertEqual(f.text, "안녕 ")
        XCTAssertEqual(s.learnedCount, 0)
        XCTAssertFalse(s.learnedByRevert)
        XCTAssertEqual(s.revertCounts, [Session.keepKey("dkssud", .en): 2])
        // 처음 되돌린 것을 취소하면 횟수가 남지 않음
        let t = session(.en)
        var g = FakeField()
        g.type(t, "dkssud ")
        if let e = t.toggle() { g.apply(e) }
        XCTAssertEqual(t.revertCounts.count, 1)
        if let e = t.toggle() { g.apply(e) }
        XCTAssertEqual(t.revertCounts, [:])
    }

    func testRevertingAManualFixIsNotCounted() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "hello ")
        if let e = s.fixLast() { f.apply(e) }  // 직접 한글로 고침
        if let e = s.toggle() { f.apply(e) }   // 그것을 한/영 키로 되돌림
        XCTAssertEqual(f.text, "hello ")
        XCTAssertEqual(s.revertCounts, [:])
    }

    func testRevertCountsAreBounded() {
        let s = session(.en)
        var f = FakeField()
        s.revertCounts = Dictionary(uniqueKeysWithValues: (0..<300).map { ("en:w\($0)", $0 < 10 ? 2 : 1) })
        f.type(s, "dkssud ")
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(s.revertCounts.count, 11)  // 두 번 되돌린 10개와 방금 것
        XCTAssertEqual(s.revertCounts[Session.keepKey("dkssud", .en)], 1)
    }

    func testForgetLearnedClearsRevertCounts() {
        let s = session(.en)
        s.revertCounts = ["en:dkssud": 2]
        s.forgetLearned()
        XCTAssertEqual(s.revertCounts, [:])
    }

    func testToggleAfterUndoAndMoreTypingOnlySwitchesMode() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssud ")
        if let e = s.toggle() { f.apply(e) }
        f.type(s, "hi")
        // 되돌린 뒤 글자를 쳤으면 한/영 키는 평소처럼 지금 단어만 다시 씀
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "dkssud ㅗㅑ")
        XCTAssertEqual(s.mode, .ko)
    }

    func testFixLastRightAfterConversionUndoesAndRemembers() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssud ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "dkssud ")
        XCTAssertEqual(s.mode, .en)
        f.type(s, "dkssud ")
        XCTAssertEqual(f.text, "dkssud dkssud ")
    }

    func testToggleRedoRestoresAFixedWord() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "ios ")
        if let e = s.fixLast() { f.apply(e) }  // ㅑㅐㄴ을 ios로 고치고 기억함
        XCTAssertEqual(f.text, "ios ")
        if let e = s.toggle() { f.apply(e) }  // 되돌리면 고친 것도 잊음
        XCTAssertEqual(f.text, "ㅑㅐㄴ ")
        XCTAssertTrue(s.convertWords.isEmpty)
        if let e = s.toggle() { f.apply(e) }  // 다시 누르면 고친 것과 기억이 돌아옴
        XCTAssertEqual(f.text, "ios ")
        XCTAssertEqual(s.convertWords, ["ko:ios": .en])
    }

    func testToggleMidWordRerendersCurrentWord() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkss")
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "안ㄴ")
        f.type(s, "ud")
        XCTAssertEqual(f.text, "안녕")
    }

    func testOtherKeyEndsWordWithoutConversion() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssud")
        f.feed(s, .other)
        f.type(s, " ")
        XCTAssertEqual(f.text, "dkssud ")
    }

    /// 덩어리 판정용: 키마다 고정된 P(KO). 모드와 무관함
    static func probDecide(_ table: [String: Double]) -> (String, InputMode) -> Prediction {
        { keys, mode in
            let p = table[keys] ?? (mode == .ko ? 1 : 0)
            let pOther = mode == .ko ? 1 - p : p
            return Prediction(keys: keys, mode: mode, hangul: Dubeolsik.toHangul(keys), pKo: p,
                              intended: pOther >= 0.8 ? mode.other : mode)
        }
    }

    func testCompoundSwitchesWhenPartsAgreeButEachIsUnsure() {
        // ios, com은 따로는 영어 확률 0.765라서 바꾸지 않지만, 합치면 0.914라서 바꿈
        let s = Session(mode: .ko, decide: Self.probDecide(["ios": 0.235, "com": 0.235]))
        var f = FakeField()
        f.type(s, "ios.")
        XCTAssertEqual(f.text, "ㅑㅐㄴ.")
        f.type(s, "com ")
        XCTAssertEqual(f.text, "ios.com ")
        XCTAssertEqual(s.mode, .en)
        XCTAssertEqual(s.lastCompound?.segments, 2)
    }

    func testCompoundKeepsConfidentFirstPart() {
        let s = Session(mode: .ko, decide: Self.probDecide(["github": 0.017, "com": 0.235]))
        var f = FakeField()
        f.type(s, "github.com ")
        XCTAssertEqual(f.text, "github.com ")
        XCTAssertEqual(s.mode, .en)
    }

    func testCompoundUnsureLeavesEachPart() {
        let s = Session(mode: .ko, decide: Self.probDecide(["ios": 0.235, "gksrmf": 0.999]))
        var f = FakeField()
        f.type(s, "ios.gksrmf ")
        XCTAssertEqual(f.text, "ㅑㅐㄴ.한글 ")
    }

    func testKoreanSentenceWithoutSpaceAfterPeriod() {
        var f = FakeField()
        let s = session(.en)
        f.type(s, "dkssud.gksrmf ")
        XCTAssertEqual(f.text, "안녕.한글 ")
        XCTAssertEqual(s.mode, .ko)
    }

    func testCompoundUndoRestoresAndRemembers() {
        let s = Session(mode: .ko, decide: Self.probDecide(["ios": 0.235, "com": 0.235]))
        var f = FakeField()
        f.type(s, "ios.com ")
        XCTAssertEqual(f.text, "ios.com ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "ㅑㅐㄴ.채ㅡ ")
        XCTAssertEqual(s.mode, .ko)
        f.type(s, "ios.com ")
        XCTAssertEqual(f.text, "ㅑㅐㄴ.채ㅡ ㅑㅐㄴ.채ㅡ ")
    }

    func testPeriodThenSpaceIsNotACompound() {
        let s = Session(mode: .ko, decide: Self.probDecide(["ios": 0.235, "com": 0.235]))
        var f = FakeField()
        f.type(s, "ios. com ")
        XCTAssertEqual(f.text, "ㅑㅐㄴ. 채ㅡ ")
        XCTAssertNil(s.lastCompound)
    }

    func testFixLastConvertsUnchangedWordAndRemembers() {
        let s = Session(mode: .ko, decide: Self.probDecide(["ios": 0.235]))
        var f = FakeField()
        f.type(s, "ios ")
        XCTAssertEqual(f.text, "ㅑㅐㄴ ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "ios ")
        XCTAssertEqual(s.mode, .en)
        // 고친 직후 한/영 키는 되돌리기이므로, 다른 단어를 친 뒤 한글 모드로 돌아온 상황을 setMode로 만듦
        s.setMode(.ko)
        f.type(s, "ios ")
        XCTAssertEqual(f.text, "ios ios ")
    }

    func testFixLastTwiceRestoresAndKeeps() {
        let s = Session(mode: .ko, decide: Self.probDecide(["ios": 0.235]))
        var f = FakeField()
        f.type(s, "ios ")
        if let e = s.fixLast() { f.apply(e) }
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "ㅑㅐㄴ ")
        XCTAssertEqual(s.mode, .ko)
        XCTAssertTrue(s.convertWords.isEmpty)
        f.type(s, "ios ")
        XCTAssertEqual(f.text, "ㅑㅐㄴ ㅑㅐㄴ ")
    }

    func testLearnedWordsListWhatWasTyped() {
        let s = session(.en)
        var f = FakeField()
        XCTAssertTrue(s.learnedWords.isEmpty)
        f.type(s, "dkssud ")
        if let e = s.fixLast() { f.apply(e) }  // 안녕으로 바뀐 직후 되돌림: 친 그대로 기억함
        s.setMode(.ko)
        f.type(s, "ios ")
        if let e = s.fixLast() { f.apply(e) }  // 바뀌지 않고 끝난 ㅑㅐㄴ을 ios로 고침
        XCTAssertEqual(s.learnedWords, [
            LearnedWord(key: "en:dkssud", typed: "dkssud"),
            LearnedWord(key: "ko:ios", typed: "ㅑㅐㄴ", converted: "ios"),
        ])
        XCTAssertEqual(s.learnedWords.count, s.learnedCount)
        s.forgetLearned()
        XCTAssertTrue(s.learnedWords.isEmpty)
    }

    func testForgetOneLearnedWordLeavesTheOthers() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssud ")
        if let e = s.fixLast() { f.apply(e) }
        s.setMode(.ko)
        f.type(s, "ios ")
        if let e = s.fixLast() { f.apply(e) }
        let words = s.learnedWords
        XCTAssertEqual(words.count, 2)

        // 되돌린 단어를 잊으면 dkssud를 다시 한글로 바꿈
        s.forget(words[0])
        XCTAssertEqual(s.learnedWords, [words[1]])
        s.setMode(.en)
        var g = FakeField()
        g.type(s, "dkssud ")
        XCTAssertEqual(g.text, "안녕 ")

        // 직접 고친 단어를 잊으면 ㅑㅐㄴ을 판정 없이 ios로 바꾸지 않음
        s.forget(words[1])
        XCTAssertTrue(s.learnedWords.isEmpty)
        s.setMode(.ko)
        var h = FakeField()
        h.type(s, "ios ")
        XCTAssertEqual(h.text, "ㅑㅐㄴ ")
    }

    func testFixLastAfterAutoConversionUndoes() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dkssud ")
        XCTAssertEqual(f.text, "안녕 ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "dkssud ")
    }

    func testFixLastDoesNothingAfterMoreTyping() {
        let s = Session(mode: .ko, decide: Self.probDecide(["ios": 0.235]))
        var f = FakeField()
        f.type(s, "ios gk")
        if let e = s.fixLast() { f.apply(e) }
        // 치는 중인 단어(gk)만 영문으로 다시 씀
        XCTAssertEqual(f.text, "ㅑㅐㄴ gk")
    }

    func testFixLastCompound() {
        let s = Session(mode: .ko, decide: Self.probDecide(["ios": 0.235, "gksrmf": 0.999]))
        var f = FakeField()
        f.type(s, "ios.gksrmf ")
        XCTAssertEqual(f.text, "ㅑㅐㄴ.한글 ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "ios.gksrmf ")
    }

    func testOtherJoinersFormCompounds() {
        let table = ["github": 0.017, "com": 0.235, "zereight": 0.235, "kebab": 0.235, "case": 0.235, "snake": 0.235]
        let s = Session(mode: .ko, decide: Self.probDecide(table))
        var f = FakeField()
        f.type(s, "github.com/zereight ")
        XCTAssertEqual(f.text, "github.com/zereight ")
        if let e = s.toggle() { f.apply(e) }
        f = FakeField()
        f.type(s, "kebab-case snake_case ")
        XCTAssertEqual(f.text, "kebab-case snake_case ")
    }
}
