// 실제 키 입력 벤치마크. 테스트 창에 키를 보내고, 창에 남은 글자를 기대 결과와 비교함.
//
//   autolang-bench --cases ../models/bench_cases.json --out results.json --target Catchtype --toggle capslock
//
// --target 이름의 앱이 가진 메뉴바 항목 제목("가" 또는 "A")이나 툴팁 끝("(가)", "(A)")으로 그 앱의 한/영 상태를 읽고,
// 사례의 입력 모드와 다르면 모드를 맞춤. --toggle primer(기본)는 확실한 단어를 먼저 쳐서 대상 앱이
// 스스로 모드를 바꾸게 함. 합성한 한/영 키를 받지 않는 앱이 있어서임.
// 창이 맨 앞이 아니게 되면 키를 보내지 않고 멈춤.

import AppKit
import ApplicationServices
import AutolangCore

struct Case: Codable {
    let id: Int
    let group: String
    let mode: String
    let keys: String
    let expected: String
}

struct Outcome: Codable {
    let id: Int
    let group: String
    let mode: String
    let keys: String
    let expected: String
    let got: String
    let ok: Bool
}

enum BenchError: Error, CustomStringConvertible {
    case usage, notFrontmost, noTarget(String), modeStuck(String)

    var description: String {
        switch self {
        case .usage: return "usage: autolang-bench --cases F --out F --target NAME [--toggle primer|capslock|rightcmd] [--limit N] [--wait MS] [--set-mode no] [--resume yes]"
        case .notFrontmost: return "bench window is not frontmost; stopped before sending more keys"
        case .noTarget(let name): return "no running app named \(name) with a menu bar item"
        case .modeStuck(let want): return "could not switch target to \(want) mode"
        }
    }
}

struct Options {
    var cases = ""
    var out = ""
    var target = ""
    var toggle = "primer"
    var limit = Int.max
    var waitMs = 300
    var setModes = true
    var resume = false

    init(_ argv: [String]) throws {
        var it = argv.makeIterator()
        while let flag = it.next() {
            guard let value = it.next() else { throw BenchError.usage }
            switch flag {
            case "--cases": cases = value
            case "--out": out = value
            case "--target": target = value
            case "--toggle": toggle = value
            case "--limit": limit = Int(value) ?? limit
            case "--wait": waitMs = Int(value) ?? waitMs
            case "--set-mode": setModes = value != "no"
            case "--resume": resume = value == "yes"
            default: throw BenchError.usage
            }
        }
        if cases.isEmpty || out.isEmpty || target.isEmpty { throw BenchError.usage }
    }
}

final class Typist {
    let source = CGEventSource(stateID: .hidSystemState)
    /// 키를 보내기 직전마다 확인함. false면 키를 보내지 않음
    var canSend: () -> Bool = { true }
    private(set) var blocked = false

    func key(_ code: UInt16, shift: Bool = false, flags extra: CGEventFlags = []) {
        if blocked || !canSend() {
            blocked = true
            return
        }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
            e.flags = (shift ? CGEventFlags.maskShift : []).union(extra)
            e.post(tap: .cghidEventTap)
            usleep(12_000)
        }
    }

    func modifierTap(_ code: UInt16, flag: CGEventFlags) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)!
            e.type = .flagsChanged
            e.flags = down ? flag : []
            e.post(tap: .cghidEventTap)
            usleep(30_000)
        }
    }

    /// 글자를 침. "⌥"는 Autolang의 마지막 단어 고치기 단축키(⌥⇧Space)를 보냄
    func type(_ text: String) {
        for ch in text {
            if ch == "⌥" {
                key(USKeyboard.space, flags: [.maskAlternate, .maskShift])
                usleep(100_000)
            } else if ch == " " {
                key(USKeyboard.space)
            } else if let k = USKeyboard.key(for: ch) {
                key(k.code, shift: k.shift)
            }
        }
    }
}

/// 대상 앱의 메뉴바 항목 제목으로 한/영 상태를 읽음
func targetMode(pid: pid_t) -> String? {
    func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }
    guard let bar = attr(AXUIElementCreateApplication(pid), "AXExtrasMenuBar"),
          let items = attr(bar as! AXUIElement, "AXChildren") as? [AXUIElement] else { return nil }
    for item in items {
        switch attr(item, "AXTitle") as? String {
        case "가": return "ko"
        case "A": return "en"
        default: break
        }
        // Catchtype 0.3.0-beta.14는 제목을 비우고 툴팁에 상태를 씀: "Catchtype 켜짐 · 영어 (A)"
        if let help = attr(item, "AXHelp") as? String {
            if help.hasSuffix("(가)") { return "ko" }
            if help.hasSuffix("(A)") { return "en" }
        }
    }
    return nil
}

final class Bench: NSObject, NSApplicationDelegate {
    let opts: Options
    let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 520, height: 160),
                          styleMask: [.titled], backing: .buffered, defer: false)
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 160))
    let typist = Typist()
    var outcomes: [Outcome] = []

    init(_ opts: Options) { self.opts = opts }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "autolang-bench (do not type)"
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.font = .systemFont(ofSize: 24)
        window.contentView = textView
        // CLI로 띄운 프로세스는 스스로 활성화되지 않으므로, 맨 위에 띄운 창을 합성 클릭으로 누름
        window.level = .floating
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(textView)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { self.run() }
    }

    func onMain<T>(_ f: () -> T) -> T { DispatchQueue.main.sync(execute: f) }

    func checkTypist() throws {
        if typist.blocked { throw BenchError.notFrontmost }
    }

    func isFront() -> Bool {
        onMain { NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() && window.isKeyWindow }
    }

    func clickWindow() {
        let point: CGPoint = onMain {
            let f = window.frame
            let screenHeight = NSScreen.screens[0].frame.height
            return CGPoint(x: f.midX, y: screenHeight - f.midY)
        }
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: typist.source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            usleep(50_000)
        }
        usleep(300_000)
    }

    func ensureFront() throws {
        if isFront() { return }
        clickWindow()
        if !isFront() { throw BenchError.notFrontmost }
    }

    static let primers = ["ko": ["gksrmf", "dkssud", "tkfkd"], "en": ["hello", "thanks", "people"]]

    func clearField() throws {
        onMain { textView.string = "" }
        try ensureFront()
        // 앞 입력의 문맥을 끊으려고 커서 이동 키를 보냄
        typist.key(USKeyboard.leftArrow)
        typist.key(USKeyboard.rightArrow)
        try checkTypist()
    }

    func setMode(_ want: String, pid: pid_t) throws {
        for attempt in 0..<3 {
            if targetMode(pid: pid) == want { return }
            try ensureFront()
            if opts.toggle == "primer" {
                try clearField()
                typist.type(Self.primers[want]![attempt])
                typist.key(USKeyboard.space)
                usleep(useconds_t(opts.waitMs * 1000))
                try clearField()
            } else if opts.toggle == "rightcmd" {
                typist.modifierTap(USKeyboard.rightCommand, flag: .maskCommand)
            } else {
                typist.modifierTap(USKeyboard.capsLock, flag: .maskAlphaShift)
            }
            usleep(250_000)
        }
        if targetMode(pid: pid) != want { throw BenchError.modeStuck(want) }
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try? enc.encode(outcomes).write(to: URL(fileURLWithPath: opts.out))
    }

    func run() {
        typist.canSend = { [unowned self] in self.isFront() }
        do {
            let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: opts.cases)))
            guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == opts.target }),
                  targetMode(pid: app.processIdentifier) != nil else { throw BenchError.noTarget(opts.target) }
            let pid = app.processIdentifier
            if opts.resume, let data = try? Data(contentsOf: URL(fileURLWithPath: opts.out)) {
                outcomes = (try? JSONDecoder().decode([Outcome].self, from: data)) ?? []
                print("resuming after \(outcomes.count) saved cases")
            }
            let done = Set(outcomes.map(\.id))
            // 시작 직후 창 클릭 등으로 흔들리는 첫 입력은 버림
            try clearField()
            typist.type("hello")
            typist.key(USKeyboard.space)
            usleep(useconds_t(opts.waitMs * 1000))
            for c in cases.prefix(opts.limit) where !done.contains(c.id) {
                let before = targetMode(pid: pid) ?? "?"
                if opts.setModes { try setMode(c.mode, pid: pid) }
                try clearField()
                typist.type(c.keys)
                typist.key(USKeyboard.space)
                try checkTypist()
                usleep(useconds_t(opts.waitMs * 1000))
                let got = onMain { textView.string }.trimmingCharacters(in: .whitespacesAndNewlines)
                print("case \(c.id) [\(c.mode)] target \(before)->\(targetMode(pid: pid) ?? "?") keys=\(c.keys) got=\(got) expected=\(c.expected)")
                outcomes.append(Outcome(id: c.id, group: c.group, mode: c.mode, keys: c.keys,
                                        expected: c.expected, got: got, ok: got == c.expected))
                if outcomes.count % 20 == 0 {
                    // 중간에 창을 뺏겨 멈추거나 프로세스가 죽어도 --resume yes로 이어 가도록 자주 저장함
                    save()
                    print("\(outcomes.count)/\(min(cases.count, opts.limit)) ok=\(outcomes.filter(\.ok).count)")
                    fflush(stdout)
                }
            }
            save()
            print("done: \(outcomes.filter(\.ok).count)/\(outcomes.count) ok -> \(opts.out)")
            exit(0)
        } catch {
            save()
            print("error after \(outcomes.count) cases: \(error)")
            exit(1)
        }
    }
}

do {
    let opts = try Options(Array(CommandLine.arguments.dropFirst()))
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let bench = Bench(opts)
    app.delegate = bench
    app.run()
} catch {
    print(error)
    exit(2)
}
