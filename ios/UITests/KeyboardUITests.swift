import XCTest

/// 시뮬레이터에서 실제 키보드 확장을 띄워 키를 누르는 시험.
/// 먼저 시뮬레이터에 Autolang 키보드가 켜져 있어야 함 (scripts/enable_sim_keyboard.sh).
final class KeyboardUITests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        app.launch()
    }

    /// Autolang 키보드가 나올 때까지 🌐 키를 누름
    private func switchToAutolang() -> XCUIElement {
        let field = app.textViews["tryField"]
        field.tap()
        // 처음 한 번 뜨는 시스템 안내(슬라이드 입력)를 닫음
        let cont = app.buttons["Continue"]
        if cont.waitForExistence(timeout: 3) { cont.tap() }
        let status = app.staticTexts.containing(NSPredicate(format: "label CONTAINS '모델'")).firstMatch
        // 새 시뮬레이터에서는 확장이 처음 뜰 때 느려서 넉넉히 기다림
        for _ in 0..<6 {
            if status.waitForExistence(timeout: 6) { break }
            if cont.exists { cont.tap() }
            let next = app.buttons["Next keyboard"].firstMatch
            guard next.waitForExistence(timeout: 3) else { break }
            next.tap()
            let a = XCTAttachment(screenshot: app.screenshot())
            a.lifetime = .keepAlways
            add(a)
        }
        XCTAssertTrue(status.exists, "Autolang 키보드가 보이지 않음: 시뮬레이터에 키보드를 켰는지 확인")
        return status
    }

    private func tapKeys(_ s: String) {
        for ch in s {
            let name = ch == " " ? "space" : String(ch)
            let key = app.buttons.matching(identifier: name).allElementsBoundByIndex
                .last(where: { $0.frame.minY > app.frame.height / 2 })
            XCTAssertNotNil(key, "키 \(name)")
            key?.tap()
        }
    }

    func testTypeKoreanOnEnglishLayout() throws {
        let status = switchToAutolang()
        let field = app.textViews["tryField"]
        tapKeys("dkssudgktpdy ")
        XCTAssertEqual(field.value as? String, "안녕하세요 ")
        tapKeys("hello ")
        XCTAssertEqual(field.value as? String, "안녕하세요 hello ")
        print("KEYBOARD STATUS: \(status.label)")
        let att = XCTAttachment(screenshot: app.screenshot())
        att.lifetime = .keepAlways
        add(att)
    }
}
