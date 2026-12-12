import AppKit
import AutolangCore

/// 단축키를 눌러서 정하는 단추. 누르면 다음 키 조합을 받아 적음 (Esc로 취소)
final class ShortcutRecorder: NSButton {
    var shortcut: Shortcut { didSet { if !recording { title = shortcut.display } } }
    /// 새 조합을 받아들이면 true. 다른 단축키와 겹치면 false를 돌려줘서 바꾸지 않음
    var onChange: (Shortcut) -> Bool = { _ in true }
    /// 받는 동안에는 이벤트 탭이 지금 단축키를 가로채지 않게 함
    var onRecording: (Bool) -> Void = { _ in }
    private var monitor: Any?
    private var recording = false

    init(_ shortcut: Shortcut) {
        self.shortcut = shortcut
        super.init(frame: .zero)
        title = shortcut.display
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(toggleRecording)
        widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func toggleRecording() { recording ? stop() : start() }

    private func start() {
        recording = true
        title = "키 조합을 누르세요"
        onRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.record(event)
            return nil
        }
    }

    func stop() {
        guard recording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        title = shortcut.display
        onRecording(false)
    }

    private func record(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var flags: CGEventFlags = []
        if mods.contains(.command) { flags.insert(.maskCommand) }
        if mods.contains(.control) { flags.insert(.maskControl) }
        if mods.contains(.option) { flags.insert(.maskAlternate) }
        if mods.contains(.shift) { flags.insert(.maskShift) }
        if event.keyCode == USKeyboard.escape && flags.isEmpty {
            stop()
            return
        }
        // Shift만으로는 글자 입력(대문자, 쌍자음)을 막아 버리므로 ⌘ ⌃ ⌥ 중 하나가 있어야 함
        guard !flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty else {
            NSSound.beep()
            return
        }
        let candidate = Shortcut(code: event.keyCode, flags: flags)
        if onChange(candidate) { shortcut = candidate } else { NSSound.beep() }
        stop()
    }
}

/// 설정 창: 일반(단축키, 동작), 앱(앱별 켜기/끄기), 기억한 단어
final class Settings: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private unowned let app: AppDelegate
    private var window: NSWindow?
    private var onOffRecorder: ShortcutRecorder!
    private var fixRecorder: ShortcutRecorder!
    private let typingBox = NSButton(checkboxWithTitle: "치는 중에 바꾸기 (단어를 다 치기 전에 확실하면 바꿈)", target: nil, action: nil)
    private let loginBox = NSButton(checkboxWithTitle: "로그인할 때 자동으로 실행", target: nil, action: nil)
    private let indicatorBox = NSButton(checkboxWithTitle: "바뀔 때 커서 근처에 잠깐 표시 (가, A)", target: nil, action: nil)
    private let statsLabel = NSTextField(wrappingLabelWithString: "")
    private let diagBox = NSButton(checkboxWithTitle: "진단 기록 남기기 (입력한 글자는 남지 않음)", target: nil, action: nil)
    private let appsTable = NSTableView()
    private let wordsTable = NSTableView()
    private let wordsCount = NSTextField(labelWithString: "")
    private var apps: [AppDelegate.AppRule] = []
    private var words: [LearnedWord] = []

    init(app: AppDelegate) { self.app = app }

    var isVisible: Bool { window?.isVisible ?? false }

    func show() {
        if window == nil { build() }
        reload()
        NSApp.activate(ignoringOtherApps: true)
        if !isVisible { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    /// 앱 상태(단축키, 체크, 목록)를 다시 읽어 그림
    func reload() {
        guard window != nil, let tap = app.tap else { return }
        onOffRecorder.shortcut = tap.onOffShortcut
        fixRecorder.shortcut = tap.fixShortcut
        typingBox.state = tap.session.typingSwitch ? .on : .off
        typingBox.isHidden = !app.typingSwitchAvailable
        loginBox.state = app.loginItemEnabled ? .on : .off
        diagBox.state = Diag.shared.enabled ? .on : .off
        indicatorBox.state = app.indicator.enabled ? .on : .off
        statsLabel.stringValue = Self.statsText(app.stats, today: app.today)
        apps = app.appRules
        words = tap.session.learnedWords
        appsTable.reloadData()
        wordsTable.reloadData()
        wordsCount.stringValue = words.isEmpty ? "기억한 단어가 없어요" : "\(words.count)개"
    }

    static func statsText(_ s: UsageStats, today: String) -> String {
        guard s.converted + s.reverted + s.fixed > 0 else { return "아직 센 것이 없어요. 바꿔 준 횟수만 세고 입력한 글자는 남기지 않아요." }
        return """
        고쳐 준 단어 \(s.converted.formatted())개 (오늘 \(s.dayConverted(today: today))개) · \(s.savedTimeText) 절약
        잘못 바꿔서 되돌린 횟수 \(s.reverted.formatted())번 · 안 바뀌어서 직접 고친 횟수 \(s.fixed.formatted())번
        \(s.since)부터 셈. 절약 시간은 단어를 지우고 한/영 키를 누르고 다시 치는 키 수에 키 하나 0.2초로 어림한 값이에요.
        """
    }

    // MARK: 화면

    private func label(_ text: String, dim: Bool = false, size: CGFloat = 13) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: size)
        l.isSelectable = false
        if dim { l.textColor = .secondaryLabelColor }
        return l
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        return b
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let r = NSStackView(views: views)
        r.orientation = .horizontal
        r.spacing = 8
        return r
    }

    private func page(_ views: [NSView]) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let v = NSView()
        v.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: v.topAnchor), stack.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: v.trailingAnchor), stack.bottomAnchor.constraint(lessThanOrEqualTo: v.bottomAnchor),
        ])
        return v
    }

    private func table(_ t: NSTableView, columns: [(id: String, title: String, width: CGFloat)]) -> NSScrollView {
        for c in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(c.id))
            col.title = c.title
            col.width = c.width
            t.addTableColumn(col)
        }
        t.dataSource = self
        t.delegate = self
        t.allowsMultipleSelection = true
        t.usesAlternatingRowBackgroundColors = true
        t.rowHeight = 22
        let scroll = NSScrollView()
        scroll.documentView = t
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: 230).isActive = true
        scroll.widthAnchor.constraint(equalToConstant: 484).isActive = true
        return scroll
    }

    private func build() {
        guard let tap = app.tap else { return }
        onOffRecorder = ShortcutRecorder(tap.onOffShortcut)
        fixRecorder = ShortcutRecorder(tap.fixShortcut)
        for (recorder, key) in [(onOffRecorder!, AppDelegate.onOffKey), (fixRecorder!, AppDelegate.fixLastKey)] {
            recorder.onChange = { [unowned self] in app.setShortcut(key, $0) }
            recorder.onRecording = { [unowned self] in app.tap?.shortcutsSuspended = $0 }
        }
        for (box, action) in [(typingBox, #selector(tapTyping)), (loginBox, #selector(tapLogin)), (diagBox, #selector(tapDiag)),
                              (indicatorBox, #selector(tapIndicator))] {
            box.target = self
            box.action = action
        }
        let fixLabel = label("마지막 단어 고치기")
        let onOffLabel = label("켜기/끄기")
        fixLabel.widthAnchor.constraint(equalToConstant: 130).isActive = true
        onOffLabel.widthAnchor.constraint(equalToConstant: 130).isActive = true
        let general = page([
            label("단축키", size: 13).bold(),
            row([fixLabel, fixRecorder, button("기본값", #selector(resetFix))]),
            row([onOffLabel, onOffRecorder, button("기본값", #selector(resetOnOff))]),
            label("단추를 누른 뒤 새 키 조합을 누르세요. ⌘ ⌃ ⌥ 중 하나가 들어가야 하고, Esc로 취소해요.", dim: true, size: 12),
            label("동작", size: 13).bold(),
            typingBox, indicatorBox, loginBox,
            row([diagBox, button("기록 보기", #selector(showDiag))]),
            label("사용 통계", size: 13).bold(),
            statsLabel,
            button("통계 지우기", #selector(resetStats)),
        ])
        statsLabel.font = .systemFont(ofSize: 12)
        statsLabel.textColor = .secondaryLabelColor
        statsLabel.isSelectable = false
        statsLabel.preferredMaxLayoutWidth = 490
        let appsPage = page([
            label("기본 설정과 다르게 켜거나 끈 앱이에요. 그림·사진·영상·음악·게임·원격 접속 앱은 처음부터 꺼져 있어요.", dim: true, size: 12),
            table(appsTable, columns: [("app", "앱", 250), ("state", "Autolang", 210)]),
            row([button("앱 추가…", #selector(addApp)), button("기본 설정으로 되돌리기", #selector(removeApps))]),
        ])
        let wordsPage = page([
            label("기억한 단어예요. 바뀐 단어를 한/영 키로 3번 되돌리거나 마지막 단어 고치기를 한 번 쓰면 기억해요. 잊으면 다시 자동으로 판정해요.", dim: true, size: 12),
            table(wordsTable, columns: [("typed", "친 글자", 230), ("result", "이렇게 씀", 230)]),
            row([button("선택한 단어 잊기", #selector(forgetSelected)), button("모두 잊기", #selector(forgetAll)), wordsCount]),
        ])
        wordsCount.textColor = .secondaryLabelColor

        let tabs = NSTabView()
        for (title, view) in [("일반", general), ("앱", appsPage), ("기억한 단어", wordsPage)] {
            let item = NSTabViewItem(identifier: title)
            item.label = title
            item.view = view
            tabs.addTabViewItem(item)
        }
        tabs.translatesAutoresizingMaskIntoConstraints = false
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 470),
                         styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        w.title = "Autolang 설정"
        w.isReleasedWhenClosed = false
        w.delegate = self
        let content = NSView()
        content.addSubview(tabs)
        w.contentView = content
        NSLayoutConstraint.activate([
            tabs.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            tabs.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            tabs.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            tabs.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
        ])
        window = w
    }

    func windowWillClose(_ note: Notification) {
        onOffRecorder?.stop()
        fixRecorder?.stop()
    }

    // MARK: 표

    func numberOfRows(in tableView: NSTableView) -> Int { tableView === appsTable ? apps.count : words.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = column?.identifier.rawValue ?? ""
        let text: String
        if tableView === appsTable {
            let a = apps[row]
            text = id == "app" ? a.name : a.on ? "켬 (기본은 꺼짐: \(a.defaultOff ?? ""))" : "끔"
        } else {
            let w = words[row]
            text = id == "typed" ? w.typed : w.converted ?? "친 그대로 둠"
        }
        let cell = NSTextField(labelWithString: text)
        cell.lineBreakMode = .byTruncatingTail
        return cell
    }

    // MARK: 동작

    @objc private func resetFix() { _ = app.setShortcut(AppDelegate.fixLastKey, nil) }
    @objc private func resetOnOff() { _ = app.setShortcut(AppDelegate.onOffKey, nil) }
    @objc private func tapTyping() { app.toggleTypingSwitch() }
    @objc private func tapLogin() { app.toggleLoginItem() }
    @objc private func tapDiag() { app.toggleDiagnostics() }
    @objc private func tapIndicator() { app.toggleIndicator() }
    @objc private func resetStats() { app.resetStats() }
    @objc private func showDiag() { app.showDiagnostics() }

    @objc private func addApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "추가"
        panel.message = "Autolang을 끌 앱을 고르세요. 기본으로 꺼져 있는 앱을 고르면 켜요."
        guard let window else { return }
        panel.beginSheetModal(for: window) { [unowned self] response in
            guard response == .OK else { return }
            panel.urls.forEach(app.addAppRule(url:))
        }
    }

    @objc private func removeApps() {
        appsTable.selectedRowIndexes.map { apps[$0].id }.forEach(app.removeAppRule(_:))
    }

    @objc private func forgetSelected() {
        app.forget(wordsTable.selectedRowIndexes.map { words[$0] })
    }

    @objc private func forgetAll() {
        guard !words.isEmpty, let window else { return }
        let alert = NSAlert()
        alert.messageText = "기억한 단어 \(words.count)개를 모두 잊을까요?"
        alert.informativeText = "잊은 단어는 다시 자동으로 판정해요."
        alert.addButton(withTitle: "모두 잊기")
        alert.addButton(withTitle: "취소")
        alert.beginSheetModal(for: window) { [unowned self] response in
            if response == .alertFirstButtonReturn { app.forgetLearned() }
        }
    }
}

private extension NSTextField {
    func bold() -> NSTextField {
        font = .boldSystemFont(ofSize: font?.pointSize ?? 13)
        return self
    }
}
