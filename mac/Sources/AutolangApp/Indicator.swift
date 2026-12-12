import AppKit
import ApplicationServices
import AutolangCore

/// 언어가 바뀔 때 글자 커서 근처에 잠깐 뜨는 작은 표시 (`가`, `A`, 되돌리면 `↩`).
/// 커서 위치는 접근성 API로 좌표만 읽고 글자는 읽지 않음. 위치를 알 수 없는 앱에서는 화면 아래 가운데에 띄움
final class Indicator {
    static let defaultsKey = "indicator"
    var enabled = UserDefaults.standard.object(forKey: Indicator.defaultsKey) as? Bool ?? true

    private var panel: NSPanel?
    private let label = NSTextField(labelWithString: "")
    private let queue = DispatchQueue(label: "autolang.indicator")
    private var generation = 0

    func setEnabled(_ on: Bool) {
        enabled = on
        UserDefaults.standard.set(on, forKey: Self.defaultsKey)
        if !on { panel?.orderOut(nil) }
    }

    /// 글자 커서의 화면 좌표 (왼쪽 위가 원점). 알 수 없으면 nil
    static func caretRect() -> CGRect? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.05)
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let el = focused as! AXUIElement
        var rangeValue: AnyObject?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue, CFGetTypeID(rangeValue) == AXValueGetTypeID() else { return nil }
        func bounds(_ value: AnyObject) -> CGRect? {
            var out: AnyObject?
            guard AXUIElementCopyParameterizedAttributeValue(
                el, kAXBoundsForRangeParameterizedAttribute as CFString, value, &out) == .success,
                let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
            var rect = CGRect.zero
            guard AXValueGetValue(out as! AXValue, .cgRect, &rect), usable(rect) else { return nil }
            return rect
        }
        if let rect = bounds(rangeValue) { return rect }
        // 길이 0인 범위의 좌표를 주지 않는 앱: 커서 바로 앞 글자의 오른쪽 끝을 씀
        var range = CFRange()
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range), range.location > 0 else { return nil }
        var before = CFRange(location: range.location - 1, length: 1)
        guard let value = AXValueCreate(.cfRange, &before), let rect = bounds(value) else { return nil }
        return CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height)
    }

    /// 앱이 돌려준 좌표가 글자 한 줄로 볼 만한지 (0 크기나 창 전체를 주는 앱이 있음)
    static func usable(_ r: CGRect) -> Bool {
        r.origin.x.isFinite && r.origin.y.isFinite && r.height >= 4 && r.height <= 200 && r.width <= 2000
    }

    /// 표시의 왼쪽 아래 좌표 (AppKit 좌표). 커서 바로 아래에 두고, 화면 밖으로 나가면 안쪽으로 당기거나 커서 위로 올림
    static func origin(caret: CGRect, size: CGSize, primaryHeight: CGFloat, screens: [CGRect]) -> CGPoint {
        // 접근성 좌표는 주 화면 왼쪽 위가 원점이고 아래로 커짐
        let caretBottom = primaryHeight - caret.maxY
        let caretTop = primaryHeight - caret.minY
        var p = CGPoint(x: caret.minX, y: caretBottom - size.height - 4)
        let probe = CGPoint(x: caret.midX, y: (caretBottom + caretTop) / 2)
        guard let screen = screens.first(where: { $0.contains(probe) }) ?? screens.first else { return p }
        if p.y < screen.minY { p.y = caretTop + 4 }
        p.x = min(max(p.x, screen.minX + 4), screen.maxX - size.width - 4)
        p.y = min(p.y, screen.maxY - size.height - 4)
        return p
    }

    static func text(_ feedback: KeyTap.Feedback, _ mode: InputMode) -> String {
        let glyph = mode == .ko ? "가" : "A"
        if case .reverted(_, let learned) = feedback { return learned ? "↩ \(glyph) 기억함" : "↩ \(glyph)" }
        return glyph
    }

    func show(_ feedback: KeyTap.Feedback, mode: InputMode, stay: TimeInterval = 0.7) {
        guard enabled else { return }
        generation += 1
        let mine = generation
        let text = Self.text(feedback, mode)
        // 바꿔 쓴 글자가 입력칸에 들어간 뒤의 커서 위치를 읽으려고 조금 기다림. 느린 앱이 키 처리를 막지 않게 다른 큐에서 읽음
        queue.asyncAfter(deadline: .now() + 0.06) {
            let caret = Self.caretRect()
            DispatchQueue.main.async { [weak self] in
                guard let self, mine == generation else { return }
                present(text, caret: caret, stay: stay)
            }
        }
    }

    private func present(_ text: String, caret: CGRect?, stay: TimeInterval) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        label.stringValue = text
        label.sizeToFit()
        let size = CGSize(width: max(label.frame.width + 16, 28), height: 24)
        let screens = NSScreen.screens.map(\.frame)
        let origin: CGPoint
        if let caret, let primary = NSScreen.screens.first {
            origin = Self.origin(caret: caret, size: size, primaryHeight: primary.frame.height, screens: screens)
        } else {
            let v = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero
            origin = CGPoint(x: v.midX - size.width / 2, y: v.minY + 48)
        }
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        label.frame = CGRect(x: 0, y: (size.height - label.frame.height) / 2, width: size.width, height: label.frame.height)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        let mine = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + stay) { [weak self] in
            guard let self, mine == generation else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.2
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                if mine == self?.generation { panel.orderOut(nil) }
            })
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        let back = NSVisualEffectView()
        back.material = .hudWindow
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 7
        back.layer?.masksToBounds = true
        back.autoresizingMask = [.width, .height]
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.alignment = .center
        label.textColor = .labelColor
        back.addSubview(label)
        p.contentView = back
        return p
    }
}
