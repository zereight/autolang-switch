import AutolangCore
import CoreGraphics
import XCTest
@testable import AutolangApp

final class ShortcutTests: XCTestCase {
    func testTextCanBeReadBack() {
        for text in ["opt+shift+space", "ctrl+opt+shift+space", "cmd+k", "ctrl+#122", "opt+return"] {
            let s = Shortcut(text)
            XCTAssertNotNil(s, text)
            XCTAssertEqual(s.flatMap { Shortcut($0.text) }, s, text)
        }
    }

    func testNeedsAModifier() {
        XCTAssertNil(Shortcut("space"))
        XCTAssertNil(Shortcut("#122"))
        XCTAssertNil(Shortcut("opt+nokey"))
    }

    func testDefaults() {
        XCTAssertEqual(KeyTap.defaultFix.text, "opt+shift+space")
        XCTAssertEqual(KeyTap.defaultOnOff.text, "ctrl+opt+shift+space")
        XCTAssertEqual(KeyTap.defaultFix.display, "⌥⇧Space")
    }
}

final class IndicatorTests: XCTestCase {
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    let size = CGSize(width: 28, height: 24)

    func testSitsJustBelowTheCaret() {
        // 접근성 좌표: 위에서 100 내려온 곳에 높이 20인 커서
        let caret = CGRect(x: 300, y: 100, width: 0, height: 20)
        let p = Indicator.origin(caret: caret, size: size, primaryHeight: 900, screens: [screen])
        XCTAssertEqual(p.x, 300)
        XCTAssertEqual(p.y, 900 - 120 - 24 - 4)
    }

    func testGoesAboveTheCaretAtTheBottomOfTheScreen() {
        let caret = CGRect(x: 300, y: 870, width: 0, height: 20)
        let p = Indicator.origin(caret: caret, size: size, primaryHeight: 900, screens: [screen])
        XCTAssertEqual(p.y, 900 - 870 + 4)
    }

    func testStaysInsideTheRightEdge() {
        let caret = CGRect(x: 1435, y: 100, width: 0, height: 20)
        let p = Indicator.origin(caret: caret, size: size, primaryHeight: 900, screens: [screen])
        XCTAssertEqual(p.x, 1440 - 28 - 4)
    }

    func testUsesTheScreenTheCaretIsOn() {
        // 주 화면 오른쪽에 붙은 두 번째 화면
        let second = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let caret = CGRect(x: 1445, y: 100, width: 0, height: 20)
        let p = Indicator.origin(caret: caret, size: size, primaryHeight: 900, screens: [screen, second])
        XCTAssertEqual(p.x, 1445)
    }

    func testRejectsRectsThatAreNotALineOfText() {
        XCTAssertTrue(Indicator.usable(CGRect(x: 10, y: 10, width: 0, height: 18)))
        XCTAssertFalse(Indicator.usable(CGRect(x: 10, y: 10, width: 0, height: 0)))
        XCTAssertFalse(Indicator.usable(CGRect(x: 0, y: 0, width: 1200, height: 800)))
        XCTAssertFalse(Indicator.usable(CGRect(x: CGFloat.infinity, y: 0, width: 0, height: 18)))
    }

    func testText() {
        XCTAssertEqual(Indicator.text(.converted(keys: 6), .ko), "가")
        XCTAssertEqual(Indicator.text(.toggled, .en), "A")
        XCTAssertEqual(Indicator.text(.reverted(keys: 6, learned: false), .en), "↩ A")
        XCTAssertEqual(Indicator.text(.reverted(keys: 6, learned: true), .en), "↩ A 기억함")
    }

    func testReleasesLinkPointsAtThisRepo() {
        XCTAssertEqual(AppDelegate.releasesURL.absoluteString, "https://github.com/zereight/autolang-switch/releases/latest")
    }
}
