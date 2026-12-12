import AutolangCore
import XCTest

/// 입력칸 흉내. UITextDocumentProxy처럼 글자를 쓰고 지움
final class FakeField: TextOutput {
    var text = ""
    func insert(_ s: String) { text += s }
    func deleteBackward() { if !text.isEmpty { text.removeLast() } }
    var contextBefore: String? { text.isEmpty ? nil : text }
}

final class TypingBridgeTests: XCTestCase {
    static let modelURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("../../models/detector.json").standardized

    func makeBridge(mode: InputMode = .en) throws -> (TypingBridge, FakeField) {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: Self.modelURL.path), "run scripts/train.py first")
        let detector = try Detector(contentsOf: Self.modelURL)
        let field = FakeField()
        return (TypingBridge(session: Session(mode: mode, detector: detector), output: field), field)
    }

    private func typeAll(_ s: String, _ bridge: TypingBridge) {
        for ch in s { bridge.type(String(ch)) }
    }

    func testKoreanTypedOnEnglishLayoutBecomesHangul() throws {
        let (bridge, field) = try makeBridge()
        typeAll("dkssudgktpdy ", bridge)
        XCTAssertEqual(field.text, "안녕하세요 ")
        XCTAssertEqual(bridge.mode, .ko)
    }

    func testEnglishWithDigitsInKoreanModeIsRestored() throws {
        // e2e=ㄷ2ㄷ: 숫자 키가 단어를 끊지 않고 한 단어로 판정됨
        let (bridge, field) = try makeBridge(mode: .ko)
        typeAll("e2e ", bridge)
        XCTAssertEqual(field.text, "e2e ")
        XCTAssertEqual(bridge.mode, .en)
    }

    func testLeadingDigitsStillBreakTheWord() throws {
        let (bridge, field) = try makeBridge()
        typeAll("2024 3rkso ", bridge)
        XCTAssertEqual(field.text, "2024 3가내 ")
    }

    func testEnglishAfterKoreanSwitchesBack() throws {
        let (bridge, field) = try makeBridge()
        typeAll("dkssud typesafe ", bridge)
        XCTAssertEqual(field.text, "안녕 typesafe ")
        XCTAssertEqual(bridge.mode, .en)
    }

    func testEnglishStaysEnglish() throws {
        let (bridge, field) = try makeBridge()
        typeAll("hello world ", bridge)
        XCTAssertEqual(field.text, "hello world ")
    }

    func testBackspaceEditsHangulComposition() throws {
        let (bridge, field) = try makeBridge(mode: .ko)
        typeAll("gks", bridge)
        XCTAssertEqual(field.text, "한")
        bridge.backspace()
        XCTAssertEqual(field.text, "하")
        bridge.backspace()
        XCTAssertEqual(field.text, "ㅎ")
        bridge.backspace()
        XCTAssertEqual(field.text, "")
    }

    func testModeButtonUndoesJustConvertedWord() throws {
        let (bridge, field) = try makeBridge()
        typeAll("dkssud ", bridge)
        XCTAssertEqual(field.text, "안녕 ")
        bridge.toggle()
        XCTAssertEqual(field.text, "dkssud ")
        XCTAssertEqual(bridge.mode, .en)
        // 모드 단추로 되돌린 단어는 기억하지 않음 (기억은 ↺ 마지막 단어 고치기로 함)
        typeAll("dkssud ", bridge)
        XCTAssertEqual(field.text, "dkssud 안녕 ")
    }

    func testFixLastConvertsUnconvertedWord() throws {
        let (bridge, field) = try makeBridge()
        typeAll("typesafe ", bridge)
        XCTAssertEqual(field.text, "typesafe ")
        bridge.fixLast()
        XCTAssertEqual(field.text, Dubeolsik.toHangul("typesafe") + " ")
    }

    func testEnglishWithKoreanParticleIsSplit() throws {
        let (bridge, field) = try makeBridge()
        typeAll("lowrk ", bridge)
        XCTAssertEqual(field.text, "low가 ")
    }

    func testDigitsAndSymbolsPassThroughAndBreakWord() throws {
        let (bridge, field) = try makeBridge()
        typeAll("abc123 ", bridge)
        XCTAssertEqual(field.text, "abc123 ")
    }

    func testDisabledFieldTypesPlainKeys() throws {
        let (bridge, field) = try makeBridge()
        bridge.conversionEnabled = false
        typeAll("dkssudgktpdy ", bridge)
        XCTAssertEqual(field.text, "dkssudgktpdy ")
        bridge.backspace()
        bridge.backspace()
        XCTAssertEqual(field.text, "dkssudgktpd")
    }

    func testCursorMovedResetsWordState() throws {
        let (bridge, field) = try makeBridge(mode: .ko)
        typeAll("gks", bridge)
        XCTAssertEqual(field.text, "한")
        // 사용자가 다른 곳을 눌러 커서를 옮김: 입력칸 앞쪽 글자가 우리가 쓴 것과 달라짐
        field.text = "abc"
        bridge.syncWithField()
        XCTAssertEqual(bridge.session.keys, "")
        bridge.type("r")
        XCTAssertEqual(field.text, "abcㄱ")
    }

    func testSyncKeepsWordStateWhenFieldMatches() throws {
        let (bridge, field) = try makeBridge(mode: .ko)
        typeAll("gks", bridge)
        bridge.syncWithField()
        XCTAssertEqual(bridge.session.keys, "gks")
        XCTAssertEqual(field.text, "한")
    }

    func testMatchesMacTypeCommandOnSamples() throws {
        // mac의 `autolang type`과 같은 규칙으로 흘린 결과가 같아야 함
        let samples = [("dkssud gktpdy ", InputMode.en), ("git push ", .en), ("rmfjf tkdlq ", .ko)]
        for (keys, mode) in samples {
            let (bridge, field) = try makeBridge(mode: mode)
            typeAll(keys, bridge)
            let detector = try Detector(contentsOf: Self.modelURL)
            let session = Session(mode: mode, detector: detector)
            var expected = ""
            for ch in keys {
                let input: KeyInput = " .,\n/-_".contains(ch) ? .boundary(String(ch)) : .letter(ch)
                let r = session.handle(input)
                if let e = r.edit {
                    expected.removeLast(min(e.delete, expected.count))
                    expected += e.insert
                }
                if !r.swallow || r.repost { expected.append(ch) }
            }
            XCTAssertEqual(field.text, expected, keys)
        }
    }
}
