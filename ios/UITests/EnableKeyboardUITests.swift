import XCTest

/// 시뮬레이터 설정 앱에서 Autolang 키보드를 추가함. KeyboardUITests보다 먼저 한 번 돌림 (시뮬레이터에 남음).
final class EnableKeyboardUITests: XCTestCase {
    func testAddAutolangKeyboard() throws {
        // 새 시뮬레이터에서는 앱을 한 번 실행해야 설정의 키보드 목록에 Autolang이 나타남
        let host = XCUIApplication()
        host.launch()
        host.terminate()

        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        settings.launch()

        func shot(_ name: String) {
            let a = XCTAttachment(screenshot: settings.screenshot())
            a.name = name
            a.lifetime = .keepAlways
            add(a)
        }
        func tapCell(_ label: String, scroll: Bool = true) {
            let cell = settings.cells.containing(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch
            var tries = 0
            while !cell.exists && scroll && tries < 8 { settings.swipeUp(); tries += 1 }
            XCTAssertTrue(cell.waitForExistence(timeout: 5), "\(label)\n\(settings.debugDescription)")
            cell.tap()
            shot("after \(label)")
        }
        tapCell("General")
        tapCell("Keyboard")
        tapCell("Keyboards")
        // 이미 추가돼 있으면(시험을 다시 돌릴 때) 그대로 둠. 목록의 셀 이름은 "Autolang, Korean"임
        if settings.cells.containing(NSPredicate(format: "label BEGINSWITH %@", "Autolang")).firstMatch.exists { return }
        tapCell("Add New Keyboard")
        shot("add list")
        tapCell("Autolang")
        sleep(1)
        shot("final")
    }
}
