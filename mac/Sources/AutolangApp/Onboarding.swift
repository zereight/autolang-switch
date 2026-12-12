import AppKit

/// 첫 실행 안내 창: 손쉬운 사용 권한 -> ABC 자판 -> 직접 써 보기.
/// 상태는 창이 떠 있는 동안 1초마다 다시 읽음 (권한과 자판은 시스템 설정에서 바뀌므로 알림이 오지 않음)
final class Onboarding: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    struct Status {
        var trusted: Bool
        var hasLatin: Bool
        var loginItem: Bool
    }

    /// 써 보기 칸에 칠 키와 그 결과. 영문 모드에서 치면 Autolang이 한글로 바꿈
    static let tryKeys = "dkssudgktpdy"
    static let tryResult = "안녕하세요"

    private let status: () -> Status
    private let openAccessibility: () -> Void
    private let toggleLoginItem: () -> Void
    /// 써 보기 칸에 들어갈 때: 영문 모드로 맞춰서 바뀌는 것이 보이게 함
    private let prepareTry: () -> Void
    private let finished: () -> Void

    private var window: NSWindow?
    private var timer: Timer?
    private let marks = [NSTextField(labelWithString: ""), NSTextField(labelWithString: ""), NSTextField(labelWithString: "")]
    private let accessButton = NSButton(title: "시스템 설정 열기", target: nil, action: nil)
    private let keyboardButton = NSButton(title: "키보드 설정 열기", target: nil, action: nil)
    private let tryField = NSTextField(string: "")
    private let tryHint = NSTextField(wrappingLabelWithString: "")
    private let loginBox = NSButton(checkboxWithTitle: "로그인할 때 자동으로 실행", target: nil, action: nil)
    private let doneButton = NSButton(title: "시작하기", target: nil, action: nil)
    private var tried = false

    init(status: @escaping () -> Status, openAccessibility: @escaping () -> Void, toggleLoginItem: @escaping () -> Void,
         prepareTry: @escaping () -> Void, finished: @escaping () -> Void) {
        self.status = status
        self.openAccessibility = openAccessibility
        self.toggleLoginItem = toggleLoginItem
        self.prepareTry = prepareTry
        self.finished = finished
    }

    func show() {
        if window == nil { build() }
        update()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.update() }
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func label(_ text: String, size: CGFloat = 13, bold: Bool = false, dim: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
        if dim { l.textColor = .secondaryLabelColor }
        l.isSelectable = false
        return l
    }

    /// 단계 한 줄: 표시(번호 또는 ✓) + 제목과 설명 + 오른쪽 단추
    private func step(_ index: Int, _ title: String, _ detail: String, _ trailing: NSView?) -> NSView {
        let mark = marks[index]
        mark.font = .boldSystemFont(ofSize: 15)
        mark.alignment = .center
        mark.widthAnchor.constraint(equalToConstant: 24).isActive = true
        let text = NSStackView(views: [label(title, bold: true), label(detail, size: 12, dim: true)])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        let row = NSStackView(views: [mark, text] + (trailing.map { [$0] } ?? []))
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 10
        text.setContentHuggingPriority(.defaultLow, for: .horizontal)
        trailing?.setContentHuggingPriority(.required, for: .horizontal)
        return row
    }

    private func build() {
        for (button, action) in [(accessButton, #selector(tapAccessibility)), (keyboardButton, #selector(tapKeyboard)),
                                 (loginBox, #selector(tapLogin)), (doneButton, #selector(tapDone))] {
            button.target = self
            button.action = action
        }
        accessButton.bezelStyle = .rounded
        keyboardButton.bezelStyle = .rounded
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = ""
        tryField.placeholderString = "여기에 \(Self.tryKeys) 를 치고 스페이스"
        tryField.font = .systemFont(ofSize: 16)
        tryField.delegate = self
        tryHint.font = .systemFont(ofSize: 12)
        tryHint.isSelectable = false

        let tryBox = NSStackView(views: [tryField, tryHint])
        tryBox.orientation = .vertical
        tryBox.alignment = .leading
        tryBox.spacing = 6
        let tips = label("""
        • 잘못 바뀌었으면 바로 한/영 키를 누르면 되돌려요
        • 안 바뀐 단어는 ⌥⇧Space로 반대 언어로 고치고, 다음부터 그대로 기억해요
        • 비밀번호 칸은 건드리지 않고, 입력한 글자는 이 Mac 밖으로 나가지 않아요
        """, size: 12, dim: true)
        let bottom = NSStackView(views: [loginBox, NSView(), doneButton])
        bottom.orientation = .horizontal

        let stack = NSStackView(views: [
            label("Autolang 시작하기", size: 20, bold: true),
            label("한/영 키를 누르지 않고 쳐도 알맞은 언어로 바꿔 줘요. 아래 두 가지만 준비하면 돼요.", dim: true),
            step(0, "손쉬운 사용 권한", "키 입력을 보고 글자를 고쳐 쓰는 데 필요해요. 시스템 설정의 목록에서 Autolang을 켜 주세요.", accessButton),
            step(1, "ABC 자판", "Autolang이 켜져 있는 동안 입력 소스를 ABC에 두고 한글은 직접 조합해요. 한/영 키는 그대로 써요.", keyboardButton),
            step(2, "써 보기", "한/영 키를 누르지 말고 영어 자판 그대로 쳐 보세요.", nil),
            tryBox, tips, bottom,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.setCustomSpacing(4, after: stack.views[0])
        stack.setCustomSpacing(6, after: stack.views[4])
        stack.edgeInsets = NSEdgeInsets(top: 22, left: 24, bottom: 20, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 100),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Autolang"
        w.isReleasedWhenClosed = false
        w.delegate = self
        let content = NSView()
        content.addSubview(stack)
        w.contentView = content
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(equalToConstant: 500),
            tryBox.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 58),
            tryBox.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -24),
            tryField.widthAnchor.constraint(equalTo: tryBox.widthAnchor),
            bottom.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -48),
        ])
        for v in stack.views.dropLast() where v !== tryBox {
            v.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -48).isActive = true
        }
        window = w
    }

    private func setMark(_ i: Int, done: Bool) {
        marks[i].stringValue = done ? "✓" : "\(i + 1)"
        marks[i].textColor = done ? .systemGreen : .secondaryLabelColor
    }

    private func update() {
        let s = status()
        let ready = s.trusted && s.hasLatin
        setMark(0, done: s.trusted)
        setMark(1, done: s.hasLatin)
        setMark(2, done: tried)
        accessButton.isHidden = s.trusted
        keyboardButton.isHidden = s.hasLatin
        loginBox.state = s.loginItem ? .on : .off
        if ready && !tryField.isEnabled {
            tryField.isEnabled = true
            prepareTry()
            window?.makeFirstResponder(tryField)
        } else if !ready {
            tryField.isEnabled = false
        }
        if tried {
            tryHint.stringValue = "✓ 영어 자판으로 쳤는데 \(Self.tryResult)로 바뀌었어요. 이제 어디서든 그냥 치면 돼요."
            tryHint.textColor = .systemGreen
        } else {
            tryHint.stringValue = ready ? "\(Self.tryKeys) + 스페이스 → \(Self.tryResult)"
                : !s.trusted ? "손쉬운 사용 권한을 허용하면 써 볼 수 있어요." : "ABC 자판을 추가하면 써 볼 수 있어요."
            tryHint.textColor = .secondaryLabelColor
        }
        doneButton.title = ready ? "시작하기" : "나중에 하기"
    }

    func controlTextDidChange(_ note: Notification) {
        if !tried, tryField.stringValue.contains(Self.tryResult) {
            tried = true
            update()
        }
    }

    @objc private func tapAccessibility() { openAccessibility() }

    @objc private func tapKeyboard() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }

    @objc private func tapLogin() {
        toggleLoginItem()
        update()
    }

    @objc private func tapDone() { window?.close() }

    func windowWillClose(_ note: Notification) {
        timer?.invalidate()
        timer = nil
        finished()
    }
}
