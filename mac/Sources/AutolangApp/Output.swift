import AutolangCore
import CoreGraphics

/// 앱이 보낸 이벤트에 붙이는 표시. 이벤트 탭이 자기가 보낸 키를 다시 처리하지 않게 함
let syntheticTag: Int64 = 0x414C_4731

/// 편집(지우기 + 쓰기)과 원래 키 다시 보내기를 합성 키 이벤트로 보냄
final class Output {
    private let source = CGEventSource(stateID: .privateState)
    /// 보냈지만 아직 이벤트 탭을 지나가지 않은 keyDown 수 (탭은 keyDown만 받음).
    /// 0보다 크면 사용자의 다음 키도 막고 뒤에 이어 보냄
    private(set) var inFlight = 0
    private var lastPost: UInt64 = 0

    var busy: Bool {
        // 보낸 이벤트가 탭을 지나가지 않는 경우를 대비해 200ms가 지나면 비운 것으로 봄
        if inFlight > 0 && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - lastPost > 200_000_000 { inFlight = 0 }
        return inFlight > 0
    }

    func sawOwnEvent() {
        if inFlight > 0 { inFlight -= 1 }
    }

    private func post(_ e: CGEvent) {
        e.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
        e.post(tap: .cgSessionEventTap)
        if e.type == .keyDown { inFlight += 1 }
        lastPost = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    private func key(_ code: UInt16) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = []
            post(e)
        }
    }

    private func text(_ s: String) {
        // 이벤트 하나에 UTF-16 20단위까지 실을 수 있어서 나눠 보냄
        var units = Array(s.utf16)
        while !units.isEmpty {
            let chunk = Array(units.prefix(16))
            units.removeFirst(chunk.count)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                post(e)
            }
        }
    }

    func apply(_ edit: Edit) {
        for _ in 0..<edit.delete { key(USKeyboard.delete) }
        if !edit.insert.isEmpty { text(edit.insert) }
    }

    /// 막았던 원래 키를 그대로 다시 보냄
    func repost(_ event: CGEvent) {
        guard let copy = event.copy() else { return }
        post(copy)
        if let up = CGEvent(keyboardEventSource: source,
                            virtualKey: UInt16(event.getIntegerValueField(.keyboardEventKeycode)), keyDown: false) {
            up.flags = event.flags
            post(up)
        }
    }
}
