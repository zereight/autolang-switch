import AutolangCore
import UIKit

/// 한/영 전환 키가 없는 QWERTY 키보드. 친 키를 AutolangCore.Session에 넘겨 단어 끝에서 언어를 고름.
/// 스파이크: 자판은 최소한이고, 위쪽 줄에 모델 로드 시간과 메모리를 보여 줌 (확장 프로세스 메모리 한도 확인용).
final class KeyboardViewController: UIInputViewController, TextOutput {
    private var bridge: TypingBridge?
    private var shift = false
    private var loadReport = ""
    private var resets = 0

    private let status = UILabel()
    private let modeButton = KeyButton(title: "A", style: .function)
    private var letterButtons: [(key: Character, button: KeyButton)] = []
    private var shiftButton: KeyButton?
    private var repeatTimer: Timer?

    // MARK: TextOutput

    func insert(_ text: String) { textDocumentProxy.insertText(text) }
    func deleteBackward() { textDocumentProxy.deleteBackward() }
    var contextBefore: String? { textDocumentProxy.documentContextBeforeInput }

    // MARK: 생명주기

    override func viewDidLoad() {
        super.viewDidLoad()
        loadModel()
        buildKeyboard()
        refreshTraits()
        refreshUI()
    }

    private func loadModel() {
        let start = CFAbsoluteTimeGetCurrent()
        let before = footprintMB()
        guard let url = Bundle(for: Self.self).url(forResource: "detector", withExtension: "json") else {
            loadReport = "모델 파일 없음"
            return
        }
        do {
            let detector = try Detector(contentsOf: url)
            let session = Session(mode: .en, detector: detector)
            bridge = TypingBridge(session: session, output: self)
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            loadReport = String(format: "모델 %dms +%.1fMB", ms, footprintMB() - before)
        } catch {
            loadReport = "모델 로드 실패: \(error)"
        }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshTraits()
        syncWithField()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        syncWithField()
    }

    private func syncWithField() {
        guard let bridge, !bridge.session.shown.isEmpty else { return }
        bridge.syncWithField()
        if bridge.session.shown.isEmpty { resets += 1 }
        refreshUI()
    }

    /// 비밀번호, URL, 이메일 같은 칸에서는 판정하지 않고 누른 글자를 그대로 씀
    private func refreshTraits() {
        let proxy = textDocumentProxy
        let type = proxy.keyboardType ?? .default
        let typeOK = type == .default || type == .twitter || type == .webSearch
        bridge?.conversionEnabled = typeOK && !(proxy.isSecureTextEntry ?? false)
    }

    // MARK: 입력

    private func type(_ text: String) {
        if let bridge { bridge.type(text) } else { insert(text) }
        if shift, text.count == 1, text.first!.isLetter { shift = false }
        refreshUI()
    }

    private func pressLetter(_ key: Character) {
        type(String(shift ? Character(key.uppercased()) : key))
    }

    private func pressBackspace() {
        if let bridge { bridge.backspace() } else { deleteBackward() }
        refreshUI()
    }

    private func startRepeatingBackspace() {
        pressBackspace()
        repeatTimer?.invalidate()
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { _ in self?.pressBackspace() }
        }
    }

    private func stopRepeatingBackspace() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }

    // MARK: 화면

    private func refreshUI() {
        let ko = bridge?.mode == .ko
        modeButton.setTitle(ko ? "가" : "A", for: .normal)
        for (key, button) in letterButtons {
            let shown = shift ? Character(key.uppercased()) : key
            button.setTitle(String(shown), for: .normal)
            button.accessibilityLabel = String(shown)
            button.hint.text = Dubeolsik.keyToJamo[shown].map(String.init)
        }
        shiftButton?.backgroundColor = shift ? .systemBlue : KeyButton.Style.function.color
        status.text = "\(loadReport) · \(footprint()) · 남은 \(available()) · 초기화 \(resets)"
    }

    private func footprint() -> String { String(format: "%.1fMB", footprintMB()) }

    /// 이 프로세스의 실제 메모리 사용량 (iOS가 확장 프로세스를 끝낼지 판단하는 값)
    private func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private func available() -> String {
        String(format: "%.0fMB", Double(os_proc_available_memory()) / 1_048_576)
    }

    private func buildKeyboard() {
        view.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.1, alpha: 1) : UIColor(white: 0.82, alpha: 1) }
        let height = view.heightAnchor.constraint(equalToConstant: 290)
        height.priority = .init(999)
        height.isActive = true

        status.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        status.textColor = .secondaryLabel
        status.adjustsFontSizeToFitWidth = true
        modeButton.onPress = { [weak self] in self?.bridge?.toggle(); self?.refreshUI() }
        let fixButton = KeyButton(title: "↺", style: .function)
        fixButton.onPress = { [weak self] in self?.bridge?.fixLast(); self?.refreshUI() }
        let top = UIStackView(arrangedSubviews: [status, fixButton, modeButton])
        top.spacing = 6
        for b in [fixButton, modeButton] { b.widthAnchor.constraint(equalToConstant: 44).isActive = true }

        // 서로 다른 행의 키를 잇는 제약은 뷰 계층에 올린 뒤에 켜야 함 (그 전에 켜면 공통 조상이 없다는 예외가 남)
        var later: [NSLayoutConstraint] = []

        func letters(_ chars: String) -> [KeyButton] {
            chars.map { ch in
                let b = KeyButton(title: String(ch), style: .letter)
                b.onPress = { [weak self] in self?.pressLetter(ch) }
                letterButtons.append((ch, b))
                return b
            }
        }
        func symbols(_ chars: String) -> [KeyButton] {
            chars.map { ch in
                let b = KeyButton(title: String(ch), style: .letter)
                b.onPress = { [weak self] in self?.type(String(ch)) }
                return b
            }
        }
        func row(_ views: [UIView]) -> UIStackView {
            let s = UIStackView(arrangedSubviews: views)
            s.spacing = 6
            s.distribution = .fill
            return s
        }

        let digits = symbols("1234567890")
        let r1 = letters("qwertyuiop")
        let r2 = letters("asdfghjkl")
        let r3 = letters("zxcvbnm")
        let ref = r1[0]
        for b in digits + r1 + r2 + r3 where b !== ref { later.append(b.widthAnchor.constraint(equalTo: ref.widthAnchor)) }

        func spacer() -> UIView {
            let v = UIView()
            later.append(v.widthAnchor.constraint(equalTo: ref.widthAnchor, multiplier: 0.5, constant: -3))
            return v
        }
        let shiftKey = KeyButton(title: "⇧", style: .function)
        shiftKey.onPress = { [weak self] in
            guard let self else { return }
            shift.toggle()
            refreshUI()
        }
        shiftButton = shiftKey
        let back = KeyButton(title: "⌫", style: .function)
        back.onPressDown = { [weak self] in self?.startRepeatingBackspace() }
        back.onRelease = { [weak self] in self?.stopRepeatingBackspace() }
        later.append(back.widthAnchor.constraint(equalTo: ref.widthAnchor, multiplier: 1.5))

        let globe = KeyButton(title: "🌐", style: .function)
        globe.onPress = nil
        globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        globe.isHidden = !needsInputModeSwitchKey
        later.append(globe.widthAnchor.constraint(equalTo: ref.widthAnchor, multiplier: 1.25))
        let space = KeyButton(title: "space", style: .letter)
        space.onPress = { [weak self] in self?.type(" ") }
        space.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let comma = symbols(",")[0], dot = symbols(".")[0], ask = symbols("?")[0]
        for b in [comma, dot, ask] { later.append(b.widthAnchor.constraint(equalTo: ref.widthAnchor)) }
        let ret = KeyButton(title: "⏎", style: .function)
        ret.onPress = { [weak self] in self?.type("\n") }
        later.append(ret.widthAnchor.constraint(equalTo: ref.widthAnchor, multiplier: 1.75))

        let rows: [UIView] = [
            top,
            row(digits),
            row(r1),
            row([spacer()] + r2 + [spacer()]),
            row([shiftKey] + r3 + [back]),
            row([globe, comma, space, dot, ask, ret]),
        ]
        let stack = UIStackView(arrangedSubviews: rows)
        stack.axis = .vertical
        stack.spacing = 8
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
            top.heightAnchor.constraint(equalToConstant: 26),
        ])
        // 글자 줄은 모두 같은 높이 (rows[0]은 위쪽 상태 줄, rows[1]이 기준)
        for r in rows.dropFirst(2) { later.append(r.heightAnchor.constraint(equalTo: rows[1].heightAnchor)) }
        NSLayoutConstraint.activate(later)
    }
}

/// 누르는 즉시(touchDown) 동작하는 키
final class KeyButton: UIButton {
    enum Style {
        case letter, function
        var color: UIColor {
            switch self {
            case .letter: return UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.38, alpha: 1) : .white }
            case .function: return UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.24, alpha: 1) : UIColor(white: 0.68, alpha: 1) }
            }
        }
    }

    let hint = UILabel()
    var onPress: (() -> Void)? { didSet { onPressDown = onPress } }
    var onPressDown: (() -> Void)?
    var onRelease: (() -> Void)?

    init(title: String, style: Style) {
        super.init(frame: .zero)
        setTitle(title, for: .normal)
        setTitleColor(.label, for: .normal)
        titleLabel?.font = .systemFont(ofSize: style == .letter ? 22 : 18)
        backgroundColor = style.color
        layer.cornerRadius = 5
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 0, height: 1)
        hint.font = .systemFont(ofSize: 9)
        hint.textColor = .secondaryLabel
        hint.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hint)
        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
        ])
        accessibilityLabel = title
        addTarget(self, action: #selector(down), for: .touchDown)
        addTarget(self, action: #selector(up), for: [.touchUpInside, .touchUpOutside, .touchCancel])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func down() { onPressDown?() }
    @objc private func up() { onRelease?() }
}
