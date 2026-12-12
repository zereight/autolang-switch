import Carbon
import Foundation

/// 입력 소스를 ABC로 고정하고, 사용자가 한/영 키로 한국어 입력 소스를 고르면 알려 줌
final class InputSources {
    var onToggle: () -> Void = {}
    /// ABC도 한국어도 아닌 입력 소스(일본어 등)가 골라졌는지
    var onForeign: (Bool) -> Void = { _ in }
    /// Autolang이 지금 키를 처리하는지. 꺼져 있으면 한국어 입력 소스를 그대로 둠
    var isActive: () -> Bool = { true }
    private var selecting = false

    static func id(_ s: TISInputSource) -> String {
        guard let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String
    }

    static func current() -> TISInputSource { TISCopyCurrentKeyboardInputSource().takeRetainedValue() }

    static func isLatin(_ s: TISInputSource) -> Bool {
        ["com.apple.keylayout.ABC", "com.apple.keylayout.US"].contains(id(s))
    }

    static func isKorean(_ s: TISInputSource) -> Bool { id(s).contains("Korean") }

    func latinSource() -> TISInputSource? {
        let props = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String] as CFDictionary
        guard let list = TISCreateInputSourceList(props, true)?.takeRetainedValue() as? [TISInputSource] else { return nil }
        return list.first { Self.id($0) == "com.apple.keylayout.ABC" } ?? list.first { Self.id($0) == "com.apple.keylayout.US" }
    }

    var hasLatin: Bool { latinSource() != nil }

    var currentIsKorean: Bool { Self.isKorean(Self.current()) }

    func koreanSource() -> TISInputSource? {
        let props = [kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String] as CFDictionary
        guard let list = TISCreateInputSourceList(props, false)?.takeRetainedValue() as? [TISInputSource] else { return nil }
        return list.first { src in
            guard Self.isKorean(src), let p = TISGetInputSourceProperty(src, kTISPropertyInputSourceIsSelectCapable) else {
                return false
            }
            return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(p).takeUnretainedValue())
        }
    }

    /// Autolang이 꺼질 때 한글 모드였으면 macOS 한국어 입력기로 넘겨줌
    func selectKorean() {
        guard let ko = koreanSource(), !currentIsKorean else { return }
        selecting = true
        let status = TISSelectInputSource(ko)
        selecting = false
        Diag.shared.log("select Korean status=\(status) current=\(Self.id(Self.current()))")
    }

    func selectLatin() {
        guard let abc = latinSource(), !Self.isLatin(Self.current()) else { return }
        selecting = true
        let status = TISSelectInputSource(abc)
        selecting = false
        let now = Self.id(Self.current())
        if status != noErr || !Self.isLatin(Self.current()) {
            Diag.shared.log("select ABC failed status=\(status) current=\(now)")
        }
    }

    func start() {
        DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            queue: .main
        ) { [weak self] _ in self?.changed() }
    }

    private func changed() {
        let cur = Self.current()
        // 입력 소스 ID는 입력 내용이 아니라서 기록함 (예: com.apple.inputmethod.Korean.2SetKorean)
        Diag.shared.log("input source -> \(Self.id(cur))\(selecting ? " (selected by Autolang)" : "")")
        guard !selecting else { return }
        let korean = Self.isKorean(cur)
        let wasActive = isActive()
        onForeign(!korean && !Self.isLatin(cur))
        // 동작 중에 한국어 입력 소스가 골라졌으면 한/영 키를 누른 것임. 꺼져 있을 때는 macOS 입력기가 그대로 씀
        if korean && wasActive && isActive() {
            onToggle()
            selectLatin()
        }
    }
}
