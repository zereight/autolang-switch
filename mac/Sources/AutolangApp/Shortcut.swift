import AutolangCore
import CoreGraphics

/// 키 하나와 보조 키 조합. "ctrl+opt+shift+space" 같은 글로 정하고 읽음
struct Shortcut: Equatable {
    let code: UInt16
    let flags: CGEventFlags

    static let modifierMask: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]
    static let namedKeys: [String: UInt16] = [
        "space": USKeyboard.space, "return": USKeyboard.returnKey, "tab": USKeyboard.tab, "escape": USKeyboard.escape,
    ]

    init(code: UInt16, flags: CGEventFlags) {
        self.code = code
        self.flags = flags.intersection(Self.modifierMask)
    }

    /// 보조 키가 하나 이상 있어야 함. 글자 키 하나만으로는 입력을 막아 버리므로 받지 않음
    init?(_ text: String) {
        var flags: CGEventFlags = []
        var code: UInt16?
        for part in text.lowercased().split(separator: "+").map(String.init) {
            switch part {
            case "cmd", "command": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            default:
                if let c = Self.namedKeys[part] { code = c }
                else if part.count == 1, let c = USKeyboard.letters[Character(part)] { code = c }
                else { return nil }
            }
        }
        guard let code, !flags.isEmpty else { return nil }
        self.init(code: code, flags: flags)
    }

    func matches(_ event: CGEvent) -> Bool {
        UInt16(event.getIntegerValueField(.keyboardEventKeycode)) == code
            && event.flags.intersection(Self.modifierMask) == flags
    }

    var display: String {
        var s = ""
        if flags.contains(.maskControl) { s += "⌃" }
        if flags.contains(.maskAlternate) { s += "⌥" }
        if flags.contains(.maskShift) { s += "⇧" }
        if flags.contains(.maskCommand) { s += "⌘" }
        if let name = Self.namedKeys.first(where: { $0.value == code })?.key { return s + name.capitalized }
        if let letter = USKeyboard.codeToLetter[code] { return s + letter.uppercased() }
        return s + "#\(code)"
    }
}
