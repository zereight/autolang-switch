import AppKit
import ApplicationServices
import AutolangCore
import Carbon

/// 키보드 이벤트 탭. 키를 Session 입력으로 바꾸고, 반응대로 막거나 바꿔 씀
final class KeyTap {
    let session: Session
    let output = Output()
    var enabled = true
    /// 꺼 둔 앱, 다른 언어 입력 소스 등으로 잠시 쉬는지
    var paused = false
    var onModeChange: (InputMode) -> Void = { _ in }
    /// 켜기/끄기 단축키를 눌렀을 때
    var onToggleEnabled: () -> Void = {}
    /// 되돌리거나 고쳐서 기억할 단어가 바뀌었을 때
    var onLearn: () -> Void = {}
    /// 화면 표시와 통계에 쓰는 일. 입력한 글자는 담지 않고 단어의 키 수만 담음
    enum Feedback {
        /// 단어 끝에서 자동으로 바꿈
        case converted(keys: Int)
        /// 단어를 치는 중에 바꿈 (단어가 끝나면 converted가 따로 옴)
        case switchedEarly
        /// 바뀐 단어를 한/영 키나 마지막 단어 고치기로 되돌림. learned면 이번에 그 단어를 기억함
        case reverted(keys: Int, learned: Bool)
        /// 안 바뀐 단어를 마지막 단어 고치기로 직접 바꿈
        case fixed
        /// 한/영 키로 모드만 바꿈
        case toggled
    }
    var onFeedback: (Feedback, InputMode) -> Void = { _, _ in }
    static let defaultOnOff = Shortcut(code: USKeyboard.space, flags: [.maskControl, .maskAlternate, .maskShift])
    static let defaultFix = Shortcut(code: USKeyboard.space, flags: [.maskAlternate, .maskShift])
    var onOffShortcut = KeyTap.defaultOnOff
    var fixShortcut = KeyTap.defaultFix
    /// 설정 창에서 새 단축키를 받는 동안에는 지금 단축키를 가로채지 않음
    var shortcutsSuspended = false
    private var tap: CFMachPort?
    /// 비밀번호 칸이라서 이 단어는 건드리지 않음
    private var skipWord = false
    private var lastMode: InputMode
    private var inSecureInput = false

    init(session: Session) {
        self.session = session
        lastMode = session.mode
    }

    var isRunning: Bool { tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }

    func start() -> Bool {
        if tap != nil { return true }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue) | (1 << CGEventType.otherMouseDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, refcon in
                let me = Unmanaged<KeyTap>.fromOpaque(refcon!).takeUnretainedValue()
                return me.handle(type: type, event: event)
            }, userInfo: refcon
        ) else { return false }
        tap = port
        let src = CFMachPortCreateRunLoopSource(nil, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    /// 단어 상태를 비움. 단어 중간이면 사유를 진단 기록에 남김
    func reset(_ reason: String) {
        if !session.keys.isEmpty { Diag.shared.log("reset mid-word len=\(session.keys.count) mode=\(session.mode) reason=\(reason)") }
        session.reset()
        skipWord = false
    }

    /// 한/영 키
    func toggle() {
        guard enabled, !paused else {
            Diag.shared.log("toggle ignored enabled=\(enabled) paused=\(paused)")
            return
        }
        let len = session.keys.count
        let undoable = session.convertedKeyCount
        defer {
            if let undoable {
                onFeedback(.reverted(keys: undoable, learned: session.learnedByRevert), session.mode)
            } else if let again = session.convertedKeyCount {
                // 되돌린 직후 한/영 키를 또 눌러 다시 바꿈
                onFeedback(.converted(keys: again), session.mode)
            } else {
                onFeedback(.toggled, session.mode)
            }
        }
        if let e = session.toggle() {
            output.apply(e)
            Diag.shared.log("toggle -> \(session.mode) edit delete=\(e.delete) insert=\(e.insert.count) wordLen=\(len)")
        } else {
            Diag.shared.log("toggle -> \(session.mode)")
        }
        notifyMode()
        onLearn()
    }

    /// 마지막 단어 고치기 단축키
    func fixLast() {
        let undoable = session.convertedKeyCount
        defer {
            if let undoable {
                onFeedback(.reverted(keys: undoable, learned: true), session.mode)
            } else if session.convertedKeyCount != nil {
                onFeedback(.fixed, session.mode)
            } else if !session.keys.isEmpty {
                onFeedback(.toggled, session.mode)
            }
        }
        if let e = session.fixLast() {
            output.apply(e)
            Diag.shared.log("fix last -> \(session.mode) edit delete=\(e.delete) insert=\(e.insert.count)")
        } else {
            Diag.shared.log("fix last: nothing to fix")
        }
        notifyMode()
        onLearn()
    }

    private func notifyMode() {
        if session.mode != lastMode {
            Diag.shared.log("mode \(lastMode) -> \(session.mode)")
            lastMode = session.mode
            onModeChange(session.mode)
        }
    }

    static func input(for event: CGEvent, mode: InputMode) -> KeyInput {
        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate) {
            return .other
        }
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        let shift = flags.contains(.maskShift)
        if code == USKeyboard.delete { return .backspace }
        if let letter = USKeyboard.codeToLetter[code] {
            // Caps Lock은 영어 모드에서만 대문자로 침. 한글 모드에서는 Shift만 쌍자음/ㅒ/ㅖ로 씀
            let upper = shift != (mode == .en && flags.contains(.maskAlphaShift))
            return .letter(upper ? Character(letter.uppercased()) : letter)
        }
        switch code {
        case USKeyboard.space: return .boundary(" ")
        case USKeyboard.returnKey, 76: return .boundary("\n")
        case USKeyboard.tab: return .boundary("\t")
        case 47: return .boundary(shift ? ">" : ".")
        case 44 where !shift: return .boundary("/")
        case 27: return .boundary(shift ? "_" : "-")
        case 43: return .boundary(shift ? "<" : ",")
        case 44 where shift: return .boundary("?")
        case 18 where shift: return .boundary("!")
        case let c where !shift && USKeyboard.codeToDigit[c] != nil: return .letter(USKeyboard.codeToDigit[c]!)
        case 41: return .boundary(shift ? ":" : ";")
        default: return .other
        }
    }

    /// 지금 입력칸이 비밀번호 칸인지 접근성 API로 확인함
    static func focusedIsSecure() -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let el = focused else { return false }
        var role: AnyObject?
        var subrole: AnyObject?
        AXUIElementCopyAttributeValue(el as! AXUIElement, kAXRoleAttribute as CFString, &role)
        AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSubroleAttribute as CFString, &subrole)
        return (role as? String) == "AXSecureTextField" || (subrole as? String) == "AXSecureTextField"
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            Diag.shared.log("tap disabled by \(type == .tapDisabledByTimeout ? "timeout" : "user input"); re-enabling")
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            reset("tap disabled")
            return Unmanaged.passUnretained(event)
        }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticTag {
            output.sawOwnEvent()
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown, !shortcutsSuspended {
            let repeated = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            if onOffShortcut.matches(event) {
                if !repeated { DispatchQueue.main.async { self.onToggleEnabled() } }
                return nil
            }
            if fixShortcut.matches(event), enabled, !paused, !IsSecureEventInputEnabled() {
                if !repeated { fixLast() }
                return nil
            }
        }
        if type != .keyDown {
            reset("click")
            return Unmanaged.passUnretained(event)
        }
        if !enabled || paused || IsSecureEventInputEnabled() {
            reset(!enabled ? "disabled" : paused ? "paused" : "secure input")
            if IsSecureEventInputEnabled() && !inSecureInput { Diag.shared.log("secure input on: passing keys through") }
            inSecureInput = IsSecureEventInputEnabled()
            return pass(event)
        }
        if inSecureInput {
            inSecureInput = false
            Diag.shared.log("secure input off")
        }

        var input = Self.input(for: event, mode: session.mode)
        // 숫자는 단어 중간에서만 단어의 일부임. 첫머리 숫자는 예전처럼 단어를 끊음 (비밀번호 칸 확인도 하지 않음)
        if case .letter(let ch) = input, ch.isASCII, ch.isWholeNumber, session.keys.isEmpty { input = .other }
        if case .letter = input, session.keys.isEmpty, !skipWord {
            let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let secure = Self.focusedIsSecure()
            let ms = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1e6
            if ms > 20 { Diag.shared.log(String(format: "slow secure-field check %.0fms", ms)) }
            if secure {
                skipWord = true
                Diag.shared.log("secure field: skipping word")
            }
        }
        if skipWord {
            switch input {
            case .boundary, .other: skipWord = false
            default: break
            }
            session.reset()
            return pass(event)
        }

        let before = session.keys.count
        let switchesBefore = session.typingSwitchCount
        let r = session.handle(input)
        if session.typingSwitchCount > switchesBefore {
            Diag.shared.log("typing switch at len=\(session.keys.count) -> \(session.mode)")
            onFeedback(.switchedEarly, session.mode)
        }
        if case .boundary = input, before > 0, let n = session.convertedKeyCount {
            onFeedback(.converted(keys: n), session.mode)
        }
        switch input {
        case .boundary(let text):
            let kind = text == " " ? "space" : text == "\n" ? "return" : text == "\t" ? "tab" : "punct"
            if let p = session.lastPrediction {
                Diag.shared.log(String(format: "word len=%d mode=%@ P(KO)=%.3f -> %@ end=%@", before, p.mode.rawValue,
                                       p.pKo, p.shouldSwitch ? "switch to \(p.intended.rawValue)" : "keep", kind))
            } else if before > 0 {
                Diag.shared.log("word len=\(before) not judged (kept as typed) end=\(kind)")
            }
            if let c = session.lastCompound {
                Diag.shared.log(String(format: "compound segments=%d P(KO)=%.3f -> %@", c.segments, c.pKo,
                                       c.lang?.rawValue ?? "unsure (keep each)"))
            }
            if let l = session.lastLexicon {
                Diag.shared.log(l.stem == 0 ? "lexicon short korean word keys=\(l.tail)"
                                : l.tail > 0 ? "lexicon split english=\(l.stem) keys + korean=\(l.tail) keys"
                                             : "lexicon english word len=\(l.stem)")
            }
        case .other where before > 0:
            let f = event.flags
            let mods = [f.contains(.maskCommand) ? "cmd" : nil, f.contains(.maskControl) ? "ctrl" : nil,
                        f.contains(.maskAlternate) ? "opt" : nil].compactMap { $0 }
            Diag.shared.log("word len=\(before) ended by non-word key mods=\(mods.isEmpty ? "none" : mods.joined(separator: "+"))")
        default: break
        }
        notifyMode()
        if r.swallow {
            if let e = r.edit { output.apply(e) }
            if r.repost { output.repost(event) }
            return nil
        }
        return pass(event)
    }

    /// 보낸 이벤트가 아직 앞에 있으면 순서를 지키려고 이 키도 막고 그 뒤에 보냄
    private func pass(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        if output.busy {
            Diag.shared.log("queued key behind own events inFlight=\(output.inFlight)")
            output.repost(event)
            return nil
        }
        return Unmanaged.passUnretained(event)
    }
}
