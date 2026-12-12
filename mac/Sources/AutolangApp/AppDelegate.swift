import AppKit
import ApplicationServices
import AutolangCore
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let sources = InputSources()
    let defaults = UserDefaults.standard
    /// 모델에 치는 중 바꾸기용 앞부분 트리가 있는지
    var typingSwitchAvailable = false
    var tap: KeyTap?
    /// 사용자가 끈 앱과, 기본으로 꺼지는 앱 중 사용자가 켠 앱
    lazy var userOff = Set(defaults.stringArray(forKey: "excludedApps") ?? [])
    lazy var userOn = Set(defaults.stringArray(forKey: "includedApps") ?? [])
    var foreignSource = false
    var wasActive = false
    var permissionTimer: Timer?
    lazy var settings = Settings(app: self)
    let indicator = Indicator()
    static let statsKey = "stats"
    lazy var stats = UsageStats(dictionary: defaults.dictionary(forKey: Self.statsKey) ?? [:])
    private var statsSave: DispatchWorkItem?
    private let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    var today: String { dayFormatter.string(from: Date()) }
    static let onOffKey = "shortcut.onOff"
    static let fixLastKey = "shortcut.fixLast"
    lazy var onboarding = Onboarding(
        status: { [unowned self] in
            .init(trusted: tap?.isRunning ?? false, hasLatin: sources.hasLatin, loginItem: loginItemEnabled)
        },
        openAccessibility: { [unowned self] in openAccessibility() },
        toggleLoginItem: { [unowned self] in toggleLoginItem() },
        prepareTry: { [unowned self] in
            tap?.reset("onboarding")
            tap?.session.setMode(.en)
            refresh()
        },
        finished: { [unowned self] in defaults.set(true, forKey: "onboardingDone") }
    )

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let detector = loadDetector() else {
            fail("판정 모델(detector.json)을 찾지 못했어요")
            return
        }
        Diag.shared.log("start \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "?") trusted=\(AXIsProcessTrusted())")
        let session = Session(mode: .en, detector: detector)
        typingSwitchAvailable = detector.supportsTypingSwitch
        session.keptAsTyped = Set(defaults.stringArray(forKey: "keptAsTyped") ?? [])
        let saved = defaults.dictionary(forKey: "convertWords") as? [String: String] ?? [:]
        session.convertWords = saved.compactMapValues(InputMode.init(rawValue:))
        session.revertCounts = defaults.dictionary(forKey: "revertCounts") as? [String: Int] ?? [:]
        // 치는 중 바꾸기: 처음에는 켬. 모델에 앞부분 트리가 없으면 켜도 동작하지 않음
        session.typingSwitch = defaults.object(forKey: "typingSwitch") as? Bool ?? true
        let tap = KeyTap(session: session)
        if let s = defaults.string(forKey: Self.onOffKey).flatMap(Shortcut.init) { tap.onOffShortcut = s }
        if let s = defaults.string(forKey: Self.fixLastKey).flatMap(Shortcut.init) { tap.fixShortcut = s }
        tap.onModeChange = { [weak self] _ in self?.refresh() }
        tap.onToggleEnabled = { [weak self] in self?.toggleEnabled() }
        tap.onLearn = { [weak self] in
            self?.saveLearned()
            self?.refresh()
        }
        tap.onFeedback = { [weak self] feedback, mode in self?.handle(feedback, mode: mode) }
        self.tap = tap

        sources.isActive = { [weak self] in self?.isActive ?? false }
        sources.onToggle = { [weak self] in self?.tap?.toggle() }
        sources.onForeign = { [weak self] foreign in
            guard self?.foreignSource != foreign else { return }
            self?.foreignSource = foreign
            self?.updateActive()
        }
        sources.start()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.tap?.reset("app switch")
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Diag.shared.log("front app -> \(app?.bundleIdentifier ?? "?")")
            self?.updateActive()
        }
        updateActive()
        startTapWhenTrusted()
        // 처음 실행이면 안내 창을 띄움. 이미 권한과 자판이 준비된 기존 사용자에게는 띄우지 않음
        if !defaults.bool(forKey: "onboardingDone") {
            if tap.isRunning && sources.hasLatin {
                defaults.set(true, forKey: "onboardingDone")
            } else {
                onboarding.show()
            }
        }
        // `open Autolang.app --args -showSettings YES` 로 설정 창을 바로 엶 (화면 확인용)
        if defaults.bool(forKey: "showSettings") { settings.show() }
        // `-showIndicator YES`: 바뀔 때 뜨는 표시를 20초 동안 띄움 (화면 확인용)
        if defaults.bool(forKey: "showIndicator") { indicator.show(.converted(keys: 0), mode: .ko, stay: 20) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        statsSave?.perform()
    }

    /// 바뀜·되돌림·고침을 통계에 세고 커서 근처에 표시함. 이벤트 탭 안에서 불리므로 저장은 모아서 함
    func handle(_ feedback: KeyTap.Feedback, mode: InputMode) {
        switch feedback {
        case .converted(let keys): stats.recordConversion(wordKeys: keys, today: today)
        case .reverted(let keys, _): stats.recordRevert(wordKeys: keys, today: today)
        case .fixed: stats.recordFix(today: today)
        case .switchedEarly, .toggled: break
        }
        indicator.show(feedback, mode: mode)
        switch feedback {
        case .switchedEarly, .toggled: return
        default: break
        }
        statsSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            defaults.set(stats.dictionary, forKey: Self.statsKey)
            statsSave = nil
            refresh()
        }
        statsSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    /// 메뉴와 설정 창에 보이는 통계 한 줄. 아직 센 것이 없으면 nil
    var statsSummary: String? {
        guard stats.converted > 0 else { return nil }
        return "오늘 \(stats.dayConverted(today: today))번 · 지금까지 \(stats.converted.formatted())번 고쳐 줌 (\(stats.savedTimeText) 절약)"
    }

    func resetStats() {
        statsSave?.cancel()
        statsSave = nil
        stats = UsageStats()
        defaults.removeObject(forKey: Self.statsKey)
        refresh()
    }

    @objc func toggleIndicator() {
        indicator.setEnabled(!indicator.enabled)
        refresh()
    }

    func loadDetector() -> Detector? {
        let env = ProcessInfo.processInfo.environment["AUTOLANG_MODEL"].map { URL(fileURLWithPath: $0) }
        guard let url = env ?? Bundle.main.url(forResource: "detector", withExtension: "json") else { return nil }
        return try? Detector(contentsOf: url)
    }

    func startTapWhenTrusted() {
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if AXIsProcessTrustedWithOptions(prompt), tap?.start() == true {
            updateActive()
            return
        }
        refresh()
        // 권한을 허용할 때까지 2초마다 다시 시도함
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            if AXIsProcessTrusted(), self?.tap?.start() == true {
                t.invalidate()
                self?.updateActive()
            }
        }
    }

    var frontApp: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }

    /// 앱이 꺼져 있는 이유. 켜져 있으면 nil
    func offReason(_ app: NSRunningApplication?) -> String? {
        guard let app, let id = app.bundleIdentifier else { return nil }
        if userOff.contains(id) { return "직접 끔" }
        if userOn.contains(id) { return nil }
        return AppRules.defaultOffReason(bundleID: id, url: app.bundleURL).map { "\($0) 앱이라 기본으로 꺼짐" }
    }

    var isActive: Bool { tap.map { $0.isRunning && $0.enabled && !$0.paused } ?? false }

    /// 쉬는지 다시 계산함. 켜지고 꺼질 때 입력 소스를 주고받음
    func updateActive() {
        guard let tap else { return }
        let paused = foreignSource || offReason(frontApp) != nil
        if tap.paused != paused { Diag.shared.log("paused=\(paused) foreignSource=\(foreignSource)") }
        tap.paused = paused
        let active = isActive
        if active != wasActive {
            wasActive = active
            if active {
                // 넘겨받음: macOS 한국어 입력기가 켜져 있었으면 한글 모드로 시작하고 입력 소스는 ABC로 바꿈
                let ko = sources.currentIsKorean
                tap.session.setMode(ko ? .ko : .en)
                if sources.hasLatin { sources.selectLatin() }
                Diag.shared.log("take over input, mode=\(tap.session.mode)")
            } else if !foreignSource && tap.session.mode == .ko {
                // 넘겨줌: 한글 모드였으면 macOS 한국어 입력기로 이어서 칠 수 있게 함
                sources.selectKorean()
                Diag.shared.log("hand over input to Korean input source")
            }
        }
        refresh()
    }

    func saveLearned() {
        guard let session = tap?.session else { return }
        defaults.set(Array(session.keptAsTyped).sorted(), forKey: "keptAsTyped")
        defaults.set(session.convertWords.mapValues(\.rawValue), forKey: "convertWords")
        if session.revertCounts.isEmpty {
            defaults.removeObject(forKey: "revertCounts")
        } else {
            defaults.set(session.revertCounts, forKey: "revertCounts")
        }
    }

    func fail(_ message: String) {
        statusItem.button?.title = "!"
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: message, action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    var loginItemEnabled: Bool { SMAppService.mainApp.status == .enabled }

    func refresh() {
        guard let tap else { return }
        let running = tap.isRunning
        // 벤치마크 도구가 이 제목으로 모드를 읽음: 동작 중이면 "가" 또는 "A"
        statusItem.button?.title = !running ? "!" : isActive ? (tap.session.mode == .ko ? "가" : "A") : "가A"
        statusItem.button?.toolTip = "Autolang"

        let menu = NSMenu()
        if !running {
            menu.addItem(item("손쉬운 사용 권한을 허용해 주세요…", #selector(openAccessibility)))
        } else if !sources.hasLatin {
            menu.addItem(NSMenuItem(title: "ABC 자판을 추가해야 동작해요", action: nil, keyEquivalent: ""))
        }
        let state = !tap.enabled ? "꺼짐" : tap.paused ? "쉬는 중" : "켜짐"
        menu.addItem(NSMenuItem(title: "Autolang \(state) · \(tap.session.mode == .ko ? "한글 (가)" : "영어 (A)")",
                                action: nil, keyEquivalent: ""))
        menu.addItem(item("\(tap.enabled ? "끄기" : "켜기")  \(tap.onOffShortcut.display)", #selector(toggleEnabled)))
        if let app = frontApp, let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier {
            let name = app.localizedName ?? id
            if let reason = offReason(app) {
                menu.addItem(item("\(name)에서 켜기 (\(reason))", #selector(toggleApp)))
            } else {
                menu.addItem(item("\(name)에서 끄기", #selector(toggleApp)))
            }
        }
        if let summary = statsSummary {
            menu.addItem(NSMenuItem(title: summary, action: nil, keyEquivalent: ""))
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "마지막 단어 고치기  \(tap.fixShortcut.display)", action: nil, keyEquivalent: ""))
        if tap.session.learnedCount > 0 {
            menu.addItem(learnedItem(tap.session))
            menu.addItem(item("기억한 단어 \(tap.session.learnedCount)개 잊기", #selector(forgetLearned)))
        }
        if typingSwitchAvailable {
            let typing = item("치는 중에 바꾸기", #selector(toggleTypingSwitch))
            typing.state = tap.session.typingSwitch ? .on : .off
            menu.addItem(typing)
        }
        let login = item("로그인 시 자동 실행", #selector(toggleLoginItem))
        login.state = loginItemEnabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item(Diag.shared.enabled ? "진단 기록 끄기" : "진단 기록 켜기", #selector(toggleDiagnostics)))
        if FileManager.default.fileExists(atPath: Diag.shared.url.path) {
            menu.addItem(item("진단 기록 보기", #selector(showDiagnostics)))
        }
        if Diag.shared.enabled {
            menu.addItem(NSMenuItem(title: "진단 기록에는 입력한 글자가 남지 않아요", action: nil, keyEquivalent: ""))
        }
        menu.addItem(.separator())
        let settingsItem = item("설정…", #selector(showSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(item("시작 안내 보기…", #selector(showOnboarding)))
        menu.addItem(item("새 버전 받기… (지금 \(Self.version))", #selector(openReleases)))
        menu.addItem(NSMenuItem(title: "바뀐 직후 한/영 키를 누르면 되돌려요 (3번이면 기억)", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "외부로 아무것도 보내지 않아요", action: nil, keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        if settings.isVisible { settings.reload() }
    }

    func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        return it
    }

    /// 기억한 단어를 되돌린 단어와 직접 고친 단어로 나눠 보여 주는 하위 메뉴. 단어를 누르면 그 단어만 잊음
    func learnedItem(_ session: Session) -> NSMenuItem {
        let words = session.learnedWords
        let sub = NSMenu()
        func section(_ title: String, _ rows: [(word: LearnedWord, title: String)]) {
            guard !rows.isEmpty else { return }
            if sub.numberOfItems > 0 { sub.addItem(.separator()) }
            sub.addItem(NSMenuItem(title: title, action: nil, keyEquivalent: ""))
            for row in rows {
                let it = item(row.title, #selector(forgetWord(_:)))
                it.representedObject = row.word
                it.indentationLevel = 1
                sub.addItem(it)
            }
        }
        sub.addItem(NSMenuItem(title: "누르면 그 단어를 잊어요", action: nil, keyEquivalent: ""))
        sub.addItem(.separator())
        section("되돌린 단어 (그대로 둠)", words.filter { $0.converted == nil }.map { ($0, $0.typed) })
        section("직접 고친 단어 (이렇게 바꿈)", words.compactMap { w in w.converted.map { (w, "\(w.typed) → \($0)") } })
        let it = NSMenuItem(title: "기억한 단어 \(session.learnedCount)개 보기", action: nil, keyEquivalent: "")
        it.submenu = sub
        return it
    }

    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?" }
    /// 새 버전을 받는 곳. 앱은 네트워크를 쓰지 않으므로 직접 확인하지 않고 기본 브라우저로 이 주소를 열기만 함
    static let releasesURL = URL(string: "https://github.com/zereight/autolang-switch/releases/latest")!

    @objc func openReleases() {
        NSWorkspace.shared.open(Self.releasesURL)
    }

    @objc func toggleEnabled() {
        guard let tap else { return }
        tap.reset("enabled toggle")
        tap.enabled.toggle()
        Diag.shared.log("enabled=\(tap.enabled)")
        updateActive()
    }

    @objc func toggleApp() {
        guard let app = frontApp, let id = app.bundleIdentifier else { return }
        if offReason(app) != nil {
            userOff.remove(id)
            if AppRules.defaultOffReason(bundleID: id, url: app.bundleURL) != nil { userOn.insert(id) }
        } else {
            userOn.remove(id)
            userOff.insert(id)
        }
        saveAppRules()
    }

    func saveAppRules() {
        defaults.set(Array(userOff).sorted(), forKey: "excludedApps")
        defaults.set(Array(userOn).sorted(), forKey: "includedApps")
        updateActive()
    }

    /// 사용자가 기본 설정과 다르게 켜거나 끈 앱
    struct AppRule {
        let id: String
        let name: String
        /// true면 기본으로 꺼지는 앱을 켠 것, false면 직접 끈 것
        let on: Bool
        let defaultOff: String?
    }

    var appRules: [AppRule] {
        func rule(_ id: String, on: Bool) -> AppRule {
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            let name = url.map { FileManager.default.displayName(atPath: $0.path) } ?? id
            return AppRule(id: id, name: name, on: on, defaultOff: AppRules.defaultOffReason(bundleID: id, url: url))
        }
        return (userOff.map { rule($0, on: false) } + userOn.map { rule($0, on: true) })
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 설정 창에서 고른 앱: 기본으로 꺼지는 앱이면 켜고, 아니면 끔
    func addAppRule(url: URL) {
        guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else { return }
        if AppRules.defaultOffReason(bundleID: id, url: url) != nil {
            userOff.remove(id)
            userOn.insert(id)
        } else {
            userOn.remove(id)
            userOff.insert(id)
        }
        saveAppRules()
    }

    func removeAppRule(_ id: String) {
        userOff.remove(id)
        userOn.remove(id)
        saveAppRules()
    }

    /// 단축키를 바꿈. nil이면 기본값으로 되돌림. 다른 단축키와 같으면 바꾸지 않고 false
    func setShortcut(_ key: String, _ shortcut: Shortcut?) -> Bool {
        guard let tap else { return false }
        let isFix = key == Self.fixLastKey
        let new = shortcut ?? (isFix ? KeyTap.defaultFix : KeyTap.defaultOnOff)
        if new == (isFix ? tap.onOffShortcut : tap.fixShortcut) { return false }
        if isFix { tap.fixShortcut = new } else { tap.onOffShortcut = new }
        if shortcut == nil { defaults.removeObject(forKey: key) } else { defaults.set(new.text, forKey: key) }
        Diag.shared.log("shortcut \(key) changed")
        refresh()
        return true
    }

    func forget(_ words: [LearnedWord]) {
        words.forEach { tap?.session.forget($0) }
        saveLearned()
        refresh()
    }

    @objc func forgetWord(_ sender: NSMenuItem) {
        guard let word = sender.representedObject as? LearnedWord else { return }
        tap?.session.forget(word)
        saveLearned()
        refresh()
    }

    @objc func forgetLearned() {
        tap?.session.forgetLearned()
        saveLearned()
        refresh()
    }

    @objc func toggleTypingSwitch() {
        guard let session = tap?.session else { return }
        session.typingSwitch.toggle()
        defaults.set(session.typingSwitch, forKey: "typingSwitch")
        Diag.shared.log("typing switch=\(session.typingSwitch)")
        refresh()
    }

    @objc func toggleLoginItem() {
        do {
            if loginItemEnabled { try SMAppService.mainApp.unregister() } else { try SMAppService.mainApp.register() }
        } catch {
            Diag.shared.log("login item error: \(error.localizedDescription)")
        }
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        Diag.shared.log("login item status=\(SMAppService.mainApp.status.rawValue)")
        refresh()
    }

    @objc func toggleDiagnostics() {
        Diag.shared.setEnabled(!Diag.shared.enabled)
        refresh()
    }

    @objc func showDiagnostics() {
        NSWorkspace.shared.activateFileViewerSelecting([Diag.shared.url])
    }

    @objc func showOnboarding() { onboarding.show() }

    @objc func showSettings() { settings.show() }

    /// Opening the app again while it runs (Finder, Spotlight) shows the settings window,
    /// since a menu-bar app has no other window to bring up.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { settings.show() }
        return false
    }

    @objc func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
