// 키보드 버튼 입력을 AutolangCore.Session에 넘기고, 돌아온 편집을 입력칸에 적용함.
// UIKit에 기대지 않아서 시뮬레이터 단위 테스트로 시험함. mac의 `autolang type`(mac/Sources/autolang/main.swift)과 같은 규칙임.

import AutolangCore

/// 입력칸 쪽 (키보드 확장에서는 UITextDocumentProxy)
protocol TextOutput: AnyObject {
    func insert(_ text: String)
    func deleteBackward()
    /// 커서 앞의 글자 (현재 문단까지). 알 수 없으면 nil
    var contextBefore: String? { get }
}

final class TypingBridge {
    /// 단어 끝으로 보는 글자. mac의 KeyTap.input(for:)과 같음 (스페이스, 엔터, 탭, `.,?!;:` 와 이음 기호 `/ - _`)
    static let boundaries: Set<String> = [" ", "\n", "\t", ".", ",", "?", "!", ";", ":", "/", "-", "_"]

    let session: Session
    private unowned let output: TextOutput
    /// false면 판정하지 않고 누른 글자를 그대로 씀 (비밀번호, URL, 이메일 칸)
    var conversionEnabled = true {
        didSet { if !conversionEnabled { session.reset() } }
    }

    init(session: Session, output: TextOutput) {
        self.session = session
        self.output = output
    }

    var mode: InputMode { session.mode }

    /// 영문자 버튼. Shift를 반영한 글자를 넘김
    func letter(_ ch: Character) {
        guard conversionEnabled else { return output.insert(String(ch)) }
        apply(session.handle(.letter(ch)), original: String(ch))
    }

    /// 단어를 끝내는 글자 (스페이스, 엔터, 문장부호). 판정 뒤에 이 글자가 이어 붙음
    func boundary(_ text: String) {
        guard conversionEnabled else { return output.insert(text) }
        apply(session.handle(.boundary(text)), original: text)
    }

    /// 숫자, 기호처럼 판정 없이 단어를 끊는 글자
    func other(_ text: String) {
        if conversionEnabled { _ = session.handle(.other) }
        output.insert(text)
    }

    /// 글자나 문장부호 하나를 알맞은 입력으로 보냄
    func type(_ text: String) {
        if let ch = text.first, text.count == 1, ch.isASCII, ch.isLetter {
            letter(ch)
        } else if let ch = text.first, text.count == 1, ch.isASCII, ch.isWholeNumber, !session.keys.isEmpty {
            letter(ch)  // 단어 중간의 숫자는 단어의 일부임 (e2e, k8s). 첫머리 숫자는 아래처럼 단어를 끊음
        } else if Self.boundaries.contains(text) {
            boundary(text)
        } else {
            other(text)
        }
    }

    func backspace() {
        guard conversionEnabled else { return output.deleteBackward() }
        apply(session.handle(.backspace), original: nil)
    }

    /// 모드 버튼. 방금 바뀐 단어가 있으면 되돌리고, 아니면 모드를 바꿈
    func toggle() {
        guard conversionEnabled else { return }
        if let e = session.toggle() { apply(e) }
    }

    /// 마지막 단어 고치기: 방금 바뀐 단어는 되돌리고, 바뀌지 않은 단어는 반대 언어로 바꿈
    func fixLast() {
        guard conversionEnabled else { return }
        if let e = session.fixLast() { apply(e) }
    }

    /// 입력칸이 우리가 쓴 것과 다르면(커서를 옮김, 다른 앱에서 돌아옴) 단어 상태를 비움
    func syncWithField() {
        guard !session.shown.isEmpty else { return }
        if output.contextBefore?.hasSuffix(session.shown) != true { session.reset() }
    }

    private func apply(_ edit: Edit) {
        for _ in 0..<edit.delete { output.deleteBackward() }
        if !edit.insert.isEmpty { output.insert(edit.insert) }
    }

    /// Session.handle의 결과를 적용함. 막지 않았거나(swallow == false) 편집 뒤에 다시 보내야 하면(repost) 원래 글자도 씀
    private func apply(_ r: Reaction, original: String?) {
        if let e = r.edit { apply(e) }
        if let original {
            if !r.swallow || r.repost { output.insert(original) }
        } else if !r.swallow {
            output.deleteBackward()
        }
    }
}
