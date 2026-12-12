// 키 입력 하나에 어떻게 반응할지 정하는 상태 기계. OS와 무관해서 단위 테스트로 검증함.
//
// 입력 소스는 ABC로 고정돼 있다고 봄. 영어 모드의 글자는 그대로 통과시키고, 한글 모드의 글자는
// 원래 키를 막고 이 단어 전체를 다시 조합한 결과와 화면의 차이만큼 지우고 씀.
// 단어가 끝나는 키에서 판정해서, 반대 언어가 맞으면 단어를 지우고 바꿔 씀.
//
// 치는 중 바꾸기(typingSwitch): 글자를 칠 때마다 앞부분 트리로 판정해 반대 언어를 확신하면(prefixSwitchAt 이상) 바로 바꿈.
// 단어 끝에서는 처음 모드로 다시 판정해서, 처음 언어를 확신할 때(revertAt 이상)만 되돌림. 그래서 오타가 섞여도 바꾼 채로 남음.
// 덩어리의 둘째 조각부터, 숫자가 든 단어, 되돌린 적 있는 단어, 영문 모드의 영어 + 조사 앞부분(githubd),
// 한글 모드에서 같은 글자 반복이나 낱자음만으로 읽히는 앞부분(ㅡㅡㅡㅡ, ㅇㅁㄴㅇ)에서는 치는 중에 바꾸지 않음.
//
// github.com, README.md, kebab-case처럼 이음 기호(. / - _) 바로 뒤에 글자가 이어지면 한 덩어리로 봄.
// 조각은 이음 기호에서 바로 판정하고,
// 덩어리가 끝나면 조각마다 처음 모드에서 낸 P(KO)의 로짓을 더해 다시 판정함. 확신하면(switchAt 이상)
// 덩어리 전체를 그 언어로 다시 씀 (scripts/eval_compound.py의 seq+logit).

import Foundation

public enum KeyInput: Equatable, Sendable {
    /// ABC 자판에서 나오는 영문자 (Shift 반영)
    case letter(Character)
    case backspace
    /// 단어를 끝내는 키. 값은 그 키가 입력칸에 남기는 글자
    case boundary(String)
    /// 숫자, 기호, 방향키, 단축키, 클릭 등. 판정 없이 단어를 끊음
    case other
}

public struct Edit: Equatable, Sendable {
    /// 지울 글자 수 (백스페이스 횟수)
    public var delete: Int
    public var insert: String

    public init(delete: Int, insert: String) {
        self.delete = delete
        self.insert = insert
    }
}

public struct Reaction: Equatable, Sendable {
    /// 원래 키를 막을지
    public var swallow: Bool
    /// 원래 키 대신(또는 다시 보내기 전에) 적용할 편집
    public var edit: Edit?
    /// 편집 뒤에 원래 키를 다시 보낼지 (단어 끝 키를 변환 뒤에 이어 붙일 때)
    public var repost: Bool

    public static let pass = Reaction(swallow: false, edit: nil, repost: false)

    public static func replace(_ edit: Edit, repost: Bool = false) -> Reaction {
        Reaction(swallow: true, edit: edit, repost: repost)
    }
}

/// 메뉴에서 보여 주는 기억한 단어. 친 글자가 그대로 담기므로 로그에 남기면 안 됨
public struct LearnedWord: Equatable, Sendable {
    /// 기억할 때 쓰는 키 (keepKey)
    public let key: String
    /// 입력칸에 친 모습
    public let typed: String
    /// 직접 고친 단어가 바뀌는 모습. 되돌린 단어면 nil
    public let converted: String?

    public init(key: String, typed: String, converted: String? = nil) {
        self.key = key
        self.typed = typed
        self.converted = converted
    }
}

public final class Session {
    public private(set) var mode: InputMode
    /// 지금 단어에서 친 키
    public private(set) var keys = ""
    /// 지금 단어가 입력칸에 보이는 모습
    public private(set) var shown = ""

    /// 덩어리를 잇는 기호. 이 기호에서 조각을 판정하고, 바로 뒤에 글자가 오면 같은 덩어리로 봄
    public static let joiners: Set<String> = [".", "/", "-", "_"]

    /// 방금 바꾼 단어를 되돌릴 때 쓸 정보
    struct Undo {
        /// 기억할 때 쓰는 키 (keepKey)
        let key: String
        /// 되돌린 뒤의 모드
        let mode: InputMode
        let delete: Int
        let insert: String
        /// 지금 입력칸에 보이는 바뀐 모습(끝 키 포함, 글자 수 = delete)과 그때의 모드. 한/영 키로 되돌린 것을 다시 되돌릴 때 씀
        let back: String
        let backMode: InputMode

        /// 이 되돌리기를 취소하는 편집 정보
        var reversed: Undo { Undo(key: key, mode: backMode, delete: insert.count, insert: back, back: insert, backMode: mode) }
    }
    private var undo: Undo?
    /// 방금 끝난 단어가 바뀐 채로 있으면 그 단어의 키 수 (통계, 화면 표시용). 다음 글자를 치거나 되돌리면 nil
    public var convertedKeyCount: Int? { undo.flatMap { Self.splitKey($0.key)?.keys.count } }
    /// 한/영 키로 방금 되돌린 단어. 바로 한/영 키를 한 번 더 누르면 다시 바꿈. 다음 키를 치면 사라짐
    private var redo: (undo: Undo, convert: InputMode?, reverts: Int?)?
    /// 단어를 치는 중에 마지막 단어 고치기로 언어를 정했는지 (단어 끝에서 기억함)
    private var fixedWhileTyping = false

    /// 바뀌지 않고 끝난 마지막 단어(또는 덩어리). 그 뒤로 아무 키도 치지 않았을 때만 남음
    struct Finished {
        let key: String
        let parts: [String]
        let seps: [String]
        /// 단어가 지금 입력칸에 보이는 모습 (끝 키 제외)
        let shown: String
        /// 단어를 끝낸 키가 남긴 글자
        let end: String
        /// 지금 보이는 언어
        let lang: InputMode
    }
    private var finished: Finished?

    /// 마지막 단어 끝에서 낸 판정. 판정하지 않은 단어 끝이면 nil
    public private(set) var lastPrediction: Prediction?

    /// 마지막 덩어리 판정 (조각 수, 합친 P(KO), 확신한 언어). 덩어리가 아니면 nil
    public private(set) var lastCompound: (segments: Int, pKo: Double, lang: InputMode?)?

    /// 지금 덩어리에서 이음 기호로 끝난 조각들의 키와 그 뒤의 이음 기호
    private var segments: [String] = []
    private var seps: [String] = []
    /// 그 조각들과 이음 기호가 입력칸에 보이는 모습
    private var segmentsShown = ""
    /// 덩어리를 치기 시작할 때의 모드
    private var compoundMode: InputMode = .en
    /// 마지막 키가 덩어리 안의 이음 기호인지
    private var afterJoiner = false
    /// 바로 앞 단어가 영어로 보이고 스페이스로 끝났는지: 이때 떨어져 온 조사(`ci eh`)는 한글로 봄
    private var afterEnglish = false

    /// 되돌린 단어. (모드, 키)가 같으면 다시 바꾸지 않음
    public var keptAsTyped: Set<String> = []
    /// 사용자가 직접 바꾼 단어. (모드, 키)가 같으면 판정 없이 이 언어로 바꿈
    public var convertWords: [String: InputMode] = [:]
    /// 자동으로 바뀐 단어를 한/영 키로 되돌린 횟수. revertsToLearn번이 되면 keptAsTyped로 옮김.
    /// 한/영 키는 다음 단어를 다른 언어로 치려고 누르는 일도 많아서 한 번으로는 기억하지 않음
    public var revertCounts: [String: Int] = [:]
    /// 같은 단어를 한/영 키로 이만큼 되돌리면 기억함
    public var revertsToLearn = 3
    /// 세어 두는 단어 수의 상한. 넘으면 한 번만 되돌린 단어부터 버림
    static let revertCountLimit = 300
    /// 방금 한/영 키로 되돌린 단어를 이번에 기억했는지 (화면 표시용). 다음 키에서 거짓이 됨
    public private(set) var learnedByRevert = false

    let decide: (String, InputMode) -> Prediction
    let switchAt: Double
    /// 치는 중인 앞부분이 한국어일 확률. nil이면 치는 중 바꾸기를 못 함
    let prefixPKo: ((String, InputMode) -> Double?)?
    let prefixSwitchAt: Double
    let revertAt: Double
    /// 치는 중 바꾸기를 켤지 (앞부분 트리가 있을 때만 동작함)
    public var typingSwitch = false
    /// 치는 중에 바꾸는 가장 짧은 앞부분의 키 수
    public var typingSwitchMinKeys = 3

    /// 지금 단어의 첫 글자를 칠 때의 모드
    private var wordMode: InputMode = .en
    /// 지금 단어를 치는 중에 바꿨는지
    private var switchedEarly = false
    /// 지금 단어에서 한/영 키를 눌렀는지 (그 뒤로는 치는 중에 바꾸지 않음)
    private var userToggled = false
    /// 지금 단어를 치는 중에 한 번이라도 바꿨는지 (한/영 키로 되돌렸어도 참)
    private var switchedEarlyOnce = false
    /// 치는 중에 바꾼 순간의 키 수
    private var keysAtSwitch = 0
    /// 치는 중에 바꾼 단어 수 (진단용)
    public private(set) var typingSwitchCount = 0
    /// 영어 + 조사 분리, 한글 모드 영어 단어 판정. nil이면 트리만 씀
    let lexicon: Lexicon?

    /// 마지막 단어 끝에서 사전 규칙이 바꾼 종류 (영어 앞부분 키 수, 한국어 꼬리 키 수; 영어 단어만이면 꼬리 0, 짧은 한국어 단어면 앞부분 0). 입력한 글자는 담지 않음. 아니면 nil
    public private(set) var lastLexicon: (stem: Int, tail: Int)?

    public init(mode: InputMode = .en, switchAt: Double = 0.8, lexicon: Lexicon? = nil,
                prefixPKo: ((String, InputMode) -> Double?)? = nil, prefixSwitchAt: Double = 0.98, revertAt: Double = 0.8,
                decide: @escaping (String, InputMode) -> Prediction) {
        self.mode = mode
        self.switchAt = switchAt
        self.lexicon = lexicon
        self.prefixPKo = prefixPKo
        self.prefixSwitchAt = prefixSwitchAt
        self.revertAt = revertAt
        self.decide = decide
    }

    public convenience init(mode: InputMode = .en, detector: Detector) {
        self.init(mode: mode, switchAt: detector.switchAt, lexicon: detector.lexicon,
                  prefixPKo: detector.supportsTypingSwitch ? { detector.prefixPKo($0, mode: $1) } : nil,
                  prefixSwitchAt: detector.prefixSwitchAt, revertAt: detector.revertAt) { detector.predict($0, mode: $1) }
    }

    public static func keepKey(_ keys: String, _ mode: InputMode) -> String { "\(mode.rawValue):\(keys)" }

    static func splitKey(_ key: String) -> (mode: InputMode, keys: String)? {
        guard let i = key.firstIndex(of: ":"), let mode = InputMode(rawValue: String(key[..<i])) else { return nil }
        return (mode, String(key[key.index(after: i)...]))
    }

    public var learnedCount: Int { keptAsTyped.count + convertWords.count }

    /// 기억한 단어를 친 모습으로 돌려줌. 되돌린 단어를 먼저, 직접 고친 단어를 뒤에 두고 각각 친 모습 순으로 정렬함
    public var learnedWords: [LearnedWord] {
        let kept = keptAsTyped.compactMap { key -> LearnedWord? in
            guard let (mode, keys) = Self.splitKey(key) else { return nil }
            return LearnedWord(key: key, typed: render(keys, mode))
        }
        let fixed = convertWords.compactMap { key, lang -> LearnedWord? in
            guard let (mode, keys) = Self.splitKey(key) else { return nil }
            return LearnedWord(key: key, typed: render(keys, mode), converted: render(keys, lang))
        }
        return kept.sorted { $0.typed < $1.typed } + fixed.sorted { $0.typed < $1.typed }
    }

    public func forgetLearned() {
        keptAsTyped = []
        convertWords = [:]
        revertCounts = [:]
    }

    /// 기억한 단어 하나를 잊음. 되돌린 단어는 다시 판정하고, 직접 고친 단어는 판정 없이 바꾸지 않음
    public func forget(_ word: LearnedWord) {
        if word.converted == nil {
            keptAsTyped.remove(word.key)
            revertCounts[word.key] = nil
        } else {
            convertWords.removeValue(forKey: word.key)
        }
    }

    func render(_ keys: String, _ mode: InputMode) -> String {
        mode == .ko ? Dubeolsik.toHangul(keys) : keys
    }

    static func join(_ parts: [String], _ seps: [String]) -> String {
        var out = ""
        for (i, part) in parts.enumerated() {
            out += part
            if i < seps.count { out += seps[i] }
        }
        return out
    }

    /// 화면의 old를 new로 바꾸는 최소 편집
    static func diff(_ old: String, _ new: String) -> Edit {
        let a = Array(old), b = Array(new)
        var i = 0
        while i < a.count && i < b.count && a[i] == b[i] { i += 1 }
        return Edit(delete: a.count - i, insert: String(b[i...]))
    }

    /// 단어 상태를 비움. 클릭, 앱 전환, 비밀번호 칸 등에서 부름
    public func reset() {
        keys = ""
        shown = ""
        undo = nil
        redo = nil
        finished = nil
        afterEnglish = false
        learnedByRevert = false
        switchedEarly = false
        userToggled = false
        switchedEarlyOnce = false
        fixedWhileTyping = false
        endCompound()
    }

    /// 모드를 직접 정함 (입력 소스를 넘겨받을 때 등)
    public func setMode(_ m: InputMode) {
        reset()
        mode = m
    }

    private func endCompound() {
        segments = []
        seps = []
        segmentsShown = ""
        afterJoiner = false
    }

    /// 조각마다 낸 P(KO)의 로짓을 더한 덩어리 P(KO)
    func compoundPKo(_ parts: [String], mode: InputMode) -> Double {
        let eps = 1e-4
        var z = 0.0
        for part in parts {
            let p = min(max(decide(part, mode).pKo, eps), 1 - eps)
            z += log(p / (1 - p))
        }
        return 1 / (1 + exp(-z))
    }

    public func handle(_ input: KeyInput) -> Reaction {
        finished = nil
        redo = nil
        learnedByRevert = false
        switch input {
        case .letter(let ch):
            // 숫자는 단어 중간에서만 단어의 일부임 (e2e, k8s). 첫머리 숫자(2024, 3개)는 예전처럼 판정 없이 단어를 끊음
            if Self.isDigit(ch) && keys.isEmpty { return handle(.other) }
            undo = nil
            if !afterJoiner && keys.isEmpty { endCompound() }
            let firstOfSegment = keys.isEmpty
            if firstOfSegment {
                wordMode = mode
                switchedEarly = false
                userToggled = false
                switchedEarlyOnce = false
                fixedWhileTyping = false
            }
            afterJoiner = false
            keys.append(ch)
            if let reaction = switchWhileTyping() { return reaction }
            if mode == .en {
                shown.append(ch)
                return .pass
            }
            let new = render(keys, .ko)
            let edit = Self.diff(shown, new)
            shown = new
            return .replace(edit)

        case .backspace:
            undo = nil
            guard !keys.isEmpty else {
                endCompound()
                afterEnglish = false
                return .pass
            }
            keys.removeLast()
            if keys.isEmpty { switchedEarly = false; userToggled = false; switchedEarlyOnce = false; fixedWhileTyping = false }
            if mode == .en {
                shown.removeLast()
                return .pass
            }
            let new = render(keys, .ko)
            let edit = Self.diff(shown, new)
            shown = new
            return .replace(edit)

        case .boundary(let text):
            defer { keys = ""; shown = "" }
            undo = nil
            lastPrediction = nil
            lastCompound = nil
            lastLexicon = nil
            guard !keys.isEmpty else {
                let reaction = shortKoreanBeforePeriod(text)
                endCompound()
                return reaction ?? .pass
            }
            let early = switchedEarly, toggled = userToggled, earlyOnce = switchedEarlyOnce, fixed = fixedWhileTyping
            switchedEarly = false
            userToggled = false
            switchedEarlyOnce = false
            fixedWhileTyping = false
            if early, !keys.contains(where: Self.isDigit), let reaction = boundaryAfterTypingSwitch(text) { return reaction }
            if keys.contains(where: Self.isDigit), let reaction = boundaryWithDigits(text) { return reaction }
            if toggled && earlyOnce && mode == wordMode {
                // 치는 중에 바뀐 것을 되돌린 단어: 사용자가 정한 대로 둠. 기억은 마지막 단어 고치기로 되돌렸을 때만 함
                // (한/영 키는 다음 단어를 반대 언어로 치려고 누르는 일이 많아서 기억하면 멀쩡한 단어가 쌓임)
                if fixed { keptAsTyped.insert(Self.keepKey(keys, wordMode)) }
                afterEnglish = text == " " && mode == .en
                if Self.joiners.contains(text) {
                    if segments.isEmpty { compoundMode = wordMode }
                    segments.append(keys)
                    seps.append(text)
                    segmentsShown += shown + text
                    afterJoiner = true
                } else {
                    endCompound()
                }
                return .pass
            }
            let startMode = segments.isEmpty ? mode : compoundMode
            let inCompound = !segments.isEmpty
            let parts = segments + [keys]
            let wordKey = Self.keepKey(inCompound ? Self.join(parts, seps) : keys, startMode)
            let typedShown = segmentsShown + shown

            // 이 조각을 따로 판정함. 사용자가 직접 바꾼 단어면 판정 없이 바꿈
            var display = typedShown
            var reaction = Reaction.pass
            if !keptAsTyped.contains(wordKey) {
                let p: Prediction
                if let lang = convertWords[Self.keepKey(keys, mode)] {
                    p = Prediction(keys: keys, mode: mode, hangul: render(keys, .ko), pKo: lang == .ko ? 1 : 0,
                                   intended: lang)
                } else {
                    p = decide(keys, mode)
                }
                lastPrediction = p
                if let (target, lang) = lexiconTarget(inCompound: inCompound, boundary: text) {
                    // 사전 규칙이 트리보다 먼저: 영어 + 조사는 한 언어로만 바꾸는 트리가 못 하고,
                    // 한글 모드로 친 낱모음 영어(ㅔㅑ)는 트리가 채팅 자모와 구분하지 못함
                    display = segmentsShown + target
                    let edit = Self.diff(shown, target)
                    reaction = edit.delete == 0 && edit.insert.isEmpty ? .pass : .replace(edit, repost: true)
                    mode = lang
                } else if p.shouldSwitch {
                    display = segmentsShown + p.text
                    reaction = .replace(Edit(delete: shown.count, insert: p.text), repost: true)
                    mode = p.intended
                }
            }

            // 덩어리면 조각을 합쳐 다시 판정함
            if inCompound, !keptAsTyped.contains(wordKey) {
                let pKo = convertWords[wordKey].map { $0 == .ko ? 1.0 : 0.0 } ?? compoundPKo(parts, mode: startMode)
                let lang: InputMode? = pKo >= switchAt ? .ko : 1 - pKo >= switchAt ? .en : nil
                lastCompound = (parts.count, pKo, lang)
                if let lang {
                    let target = Self.join(parts.map { render($0, lang) }, seps)
                    let edit = Self.diff(typedShown, target)
                    reaction = edit.delete > 0 || !edit.insert.isEmpty ? .replace(edit, repost: true) : .pass
                    display = target
                    mode = lang
                }
            }

            if let edit = reaction.edit {
                undo = Undo(key: wordKey, mode: startMode, delete: edit.insert.count + text.count,
                            insert: String(Array(typedShown).suffix(edit.delete)) + text,
                            back: edit.insert + text, backMode: mode)
            } else {
                finished = Finished(key: wordKey, parts: parts, seps: seps, shown: display, end: text, lang: mode)
            }

            afterEnglish = text == " " && mode == .en && !inCompound

            if Self.joiners.contains(text) {
                // 덩어리가 이어질 수 있음. 다음 키가 글자면 같은 덩어리로 봄
                if segments.isEmpty { compoundMode = startMode }
                segments.append(keys)
                seps.append(text)
                segmentsShown = display + text
                afterJoiner = true
            } else {
                endCompound()
            }
            return reaction

        case .other:
            reset()
            return .pass
        }
    }

    static func isDigit(_ ch: Character) -> Bool { ch.isASCII && ch.isWholeNumber }

    /// 마침표 바로 뒤에 낱말 끝(스페이스, 엔터, 쉼표)이 올 때 부름. 영문 모드로 친 짧은 한국어(`zz.` `dh.`)는 마침표에서는
    /// 이름의 조각(`dl.exe`, `sk.com`)일 수 있어 그대로 두었다가, 여기서 문장 끝으로 확인되면 한글로 바꿈.
    /// 조각이 하나뿐이고(`youtube-dl.`은 제외) 친 그대로 보일 때만 함
    private func shortKoreanBeforePeriod(_ text: String) -> Reaction? {
        guard afterJoiner, segments.count == 1, seps == ["."], compoundMode == .en, mode == .en,
              !Self.joiners.contains(text), let lexicon, let seg = segments.first, segmentsShown == seg + ".",
              lexicon.shortKorean(seg, mode: .en) else { return nil }
        let key = Self.keepKey(seg, .en)
        guard !keptAsTyped.contains(key), convertWords[key] != .en else { return nil }
        let target = Dubeolsik.toHangul(seg) + "."
        lastLexicon = (0, seg.count)
        mode = .ko
        afterEnglish = false
        undo = Undo(key: key, mode: .en, delete: target.count + text.count, insert: segmentsShown + text,
                    back: target + text, backMode: .ko)
        return .replace(Edit(delete: segmentsShown.count, insert: target), repost: true)
    }

    /// 글자 하나를 keys에 더한 직후에 부름. 앞부분이 반대 언어로 확실하면 단어 전체를 그 언어로 다시 쓰고 모드를 바꿈.
    /// 바꾸지 않으면 nil (shown은 그대로 두므로 부른 쪽이 평소처럼 처리함)
    private func switchWhileTyping() -> Reaction? {
        guard typingSwitch, let prefixPKo, !switchedEarly, !userToggled, segments.isEmpty, mode == wordMode,
              keys.unicodeScalars.count >= typingSwitchMinKeys, !keys.contains(where: Self.isDigit),
              convertWords[Self.keepKey(keys, mode)] == nil else { return nil }
        // 되돌린 적 있는 단어(또는 그 단어의 앞부분)는 바꾸지 않음
        let keptPrefix = Self.keepKey(keys, mode)
        if keptAsTyped.contains(where: { $0.hasPrefix(keptPrefix) }) { return nil }
        // 영문 모드의 githubd(github + 에의 앞부분)는 단어 끝에서 영어 + 조사로 나뉠 수 있음
        if mode == .en, lexicon?.stemWithPartialTail(keys) == true { return nil }
        // 한글 모드에서 같은 글자 반복(ㅡㅡㅡㅡ, ㄴㄴㄴㄴ)이나 낱자음만(ㅇㅁㄴㅇ)으로 읽히면 채팅 자모일 수 있어서 단어 끝에 맡김
        if mode == .ko {
            let hangul = Dubeolsik.toHangul(keys)
            if Set(hangul).count == 1 || hangul.allSatisfy(Detector.isLooseConsonant) { return nil }
        }
        guard let p = prefixPKo(keys, mode) else { return nil }
        let pOther = mode == .ko ? 1 - p : p
        guard pOther >= prefixSwitchAt else { return nil }
        let target = render(keys, mode.other)
        // shown에는 아직 이번 글자가 없음: 화면을 target으로 바꾸고 원래 키는 막음
        let edit = Self.diff(shown, target)
        shown = target
        mode = mode.other
        switchedEarly = true
        switchedEarlyOnce = true
        keysAtSwitch = keys.count
        typingSwitchCount += 1
        return .replace(edit)
    }

    /// 치는 중에 바꾼 단어가 끝날 때. 처음 모드(wordMode)로 평소처럼 판정해서
    /// - 사전 규칙이 다른 모양(영어 + 조사 등)을 내면 그것으로 바꿈
    /// - 반대 언어로 바꾸는 판정이면 그대로 둠
    /// - 처음 언어로 두는 판정이면, 처음 언어일 확률이 revertAt 이상일 때만 되돌리고 아니면 바꾼 채로 둠 (오타가 섞인 단어).
    ///   다만 마지막 글자에서 바뀌었으면(바꾼 뒤로 더 친 글자가 없음) 평소대로 되돌림
    /// 바꾼 채로 끝나면 한/영 키로 되돌릴 수 있게 undo를 남김. 덩어리 안이면 nil을 돌려주어 평소 경로를 탐
    private func boundaryAfterTypingSwitch(_ text: String) -> Reaction? {
        guard segments.isEmpty else { return nil }
        let typedMode = wordMode, switched = mode
        let wordKey = Self.keepKey(keys, typedMode)
        let original = render(keys, typedMode)
        // lexiconTarget은 self.mode로 판정하므로 잠깐 처음 모드로 둠
        mode = typedMode
        let lex = lexiconTarget(inCompound: false, boundary: text)
        mode = switched
        let p = decide(keys, typedMode)
        lastPrediction = p
        var target = shown, lang = switched
        if let (t, l) = lex {
            target = t
            lang = l
        } else if !p.shouldSwitch {
            // 바꾼 뒤로 더 친 글자가 없으면(마지막 글자에서 바뀜) 평소대로 판정함: 오타가 섞인 단어로 볼 근거가 없음
            let pTyped = typedMode == .ko ? p.pKo : 1 - p.pKo
            if pTyped >= revertAt || keys.count <= keysAtSwitch {
                target = original
                lang = typedMode
            }
        }
        let edit = Self.diff(shown, target)
        mode = lang
        afterEnglish = text == " " && mode == .en
        let reaction: Reaction = edit.delete == 0 && edit.insert.isEmpty ? .pass : .replace(edit, repost: true)
        if target != original {
            // 처음 친 모습으로 되돌릴 수 있게 함 (한/영 키, 마지막 단어 고치기)
            undo = Undo(key: wordKey, mode: typedMode, delete: target.count + text.count, insert: original + text,
                        back: target + text, backMode: lang)
        } else {
            finished = Finished(key: wordKey, parts: [keys], seps: [], shown: target, end: text, lang: mode)
        }
        if Self.joiners.contains(text) {
            compoundMode = typedMode
            segments.append(keys)
            seps.append(text)
            segmentsShown = target + text
            afterJoiner = true
        } else {
            endCompound()
        }
        return reaction
    }

    /// 숫자가 든 단어가 끝날 때. 한글 모드로 친 영어 + 숫자(e2e=ㄷ2ㄷ)면 영어로 되돌리고 영문 모드로 넘어감.
    /// 그 밖에는 숫자가 단어를 끊던 예전 동작과 같게, 마지막 숫자 뒤 조각만 남겨 평소처럼 판정하게 하고 nil을 돌려줌
    /// (영문 모드의 숫자 든 단어도 그대로 두며, 조각이 없으면 판정 없이 지나감).
    private func boundaryWithDigits(_ text: String) -> Reaction? {
        endCompound()
        let wordKey = Self.keepKey(keys, mode)
        if mode == .ko, !keptAsTyped.contains(wordKey), convertWords[wordKey] == nil,
           lexicon?.englishAlnum(keys, mode: mode) == true {
            let edit = Self.diff(shown, keys)
            undo = Undo(key: wordKey, mode: .ko, delete: keys.count + text.count, insert: shown + text,
                        back: keys + text, backMode: .en)
            lastLexicon = (keys.count, 0)
            mode = .en
            afterEnglish = text == " "
            return .replace(edit, repost: true)
        }
        let tail = String(keys.reversed().prefix(while: { !Self.isDigit($0) }).reversed())
        keys = tail
        shown = render(tail, mode)
        if tail.isEmpty {
            afterEnglish = false
            return .pass
        }
        return nil
    }

    /// 사전 규칙으로 바꿀 글자와 바꾼 뒤의 모드. 덩어리(github.com 같은) 안이거나 사용자가 직접 고친 단어이면 nil
    private func lexiconTarget(inCompound: Bool, boundary: String) -> (String, InputMode)? {
        guard let lexicon, !inCompound, convertWords[Self.keepKey(keys, mode)] == nil else { return nil }
        if let sp = lexicon.split(keys, mode: mode, predict: decide) {
            lastLexicon = (sp.stem.count, sp.tail.count)
            return (sp.text, .ko)
        }
        if lexicon.englishOnly(keys, mode: mode) {
            lastLexicon = (keys.count, 0)
            return (keys, .en)
        }
        // 한글 모드로 친 짧은 영어 단어(ci=챠, the=솓)도 영어로 되돌리고 모드를 따라감: 영어 문장을 한글 모드로 치고 있으면
        // 다음 단어(cat, sat)부터 영어로 쳐져야 함
        if lexicon.shortEnglish(keys, mode: mode) {
            lastLexicon = (keys.count, 0)
            return (keys, .en)
        }
        // 사전에 없어도 영어 모양인 토큰(libobjc=ㅣㅑㅠㅐㅠㅓㅊ)은 트리가 영어 쪽으로 기울었을 때 영어로 되돌림
        if lexicon.englishShape(keys, mode: mode, predict: decide) {
            lastLexicon = (keys.count, 0)
            return (keys, .en)
        }
        // 한글 모드로 친 대문자 약어(TC=ㅆㅊ, QA=ㅃㅁ)는 영어로 되돌림. 약어는 한국어 문장 안에서 쓰는 일이 많아서 한글 모드는 그대로 둠
        if lexicon.englishAcronym(keys, mode: mode) {
            lastLexicon = (keys.count, 0)
            return (keys, .ko)
        }
        // 짧은 한국어 단어(dh=오)는 이음 기호(. / - _) 앞에서는 바꾸지 않음: sk-proj-..., youtube-dl 같은 이름의 조각임
        if !Self.joiners.contains(boundary), lexicon.shortKorean(keys, mode: mode) {
            lastLexicon = (0, keys.count)
            return (Dubeolsik.toHangul(keys), .ko)
        }
        // 영어 단어 바로 뒤에 떨어져 온 조사와 부사(ci eh=ci 도, ci Eh=ci 또)는 한글로 봄. 한국어에서 조사는 앞말에 붙어 쓰여서 낱말로는 드물지만(도 300회),
        // 영문 모드에서 단독으로 보면 영어 eh(7.5만 회)가 이겨서 단어 하나만으로는 판정할 수 없음. 이음 기호(- / _) 앞은 이름의 조각일 수 있어 제외
        if afterEnglish, !Self.joiners.subtracting(["."]).contains(boundary), lexicon.isContextWord(keys, mode: mode) {
            lastLexicon = (0, keys.count)
            return (Dubeolsik.toHangul(keys), .ko)
        }
        return nil
    }

    /// 방금 바꾼 단어를 되돌림. learn이면 친 그대로 기억해서 다음부터 바꾸지 않음(마지막 단어 고치기).
    /// 한/영 키는 횟수만 세다가 revertsToLearn번째에 기억하고, 바로 한 번 더 누르면 다시 바꿀 수 있게 redo를 남김
    private func undoLast(_ u: Undo, learn: Bool) -> Edit {
        undo = nil
        mode = u.mode
        let convert = convertWords.removeValue(forKey: u.key)
        if learn {
            keptAsTyped.insert(u.key)
            revertCounts[u.key] = nil
            redo = nil
        } else {
            // 직접 고친 단어를 되돌린 것은 자동 변환이 틀린 것이 아니므로 세지 않음
            let before = convert == nil ? revertCounts[u.key] ?? 0 : nil
            if let before { countRevert(u.key, before + 1) }
            redo = (u.reversed, convert, before)
        }
        return Edit(delete: u.delete, insert: u.insert)
    }

    /// 한/영 키로 되돌린 횟수를 적고, 충분히 되돌렸으면 친 그대로 기억함
    private func countRevert(_ key: String, _ n: Int) {
        if n >= revertsToLearn {
            revertCounts[key] = nil
            keptAsTyped.insert(key)
            learnedByRevert = true
            return
        }
        revertCounts[key] = n
        if revertCounts.count > Self.revertCountLimit {
            revertCounts = revertCounts.filter { $0.value > 1 || $0.key == key }
        }
    }

    /// 한/영 키. 방금 바꾼 단어가 있으면 되돌리고(기억하지 않음), 방금 되돌린 단어가 있으면 다시 바꾸고,
    /// 아니면 모드를 바꾸며 지금 단어도 새 모드로 다시 씀. 돌려준 편집은 키를 막을 필요 없이 바로 적용하면 됨.
    public func toggle() -> Edit? {
        // 덩어리 도중에 한/영 키를 누르면 사용자가 정한 것으로 보고 덩어리 판정을 하지 않음
        endCompound()
        finished = nil
        afterEnglish = false
        learnedByRevert = false
        if let u = undo { return undoLast(u, learn: false) }
        if let r = redo {
            // 되돌린 직후 한/영 키를 또 누름: 되돌리기를 취소하고, 다시 한/영 키로 되돌릴 수 있게 함
            redo = nil
            if let c = r.convert { convertWords[r.undo.key] = c }
            if let before = r.reverts {
                // 되돌리기를 취소했으니 센 것도, 이번에 기억한 것도 없던 일로 함
                keptAsTyped.remove(r.undo.key)
                revertCounts[r.undo.key] = before > 0 ? before : nil
            }
            undo = r.undo.reversed
            mode = r.undo.mode
            return Edit(delete: r.undo.delete, insert: r.undo.insert)
        }
        mode = mode.other
        guard !keys.isEmpty else { return nil }
        // 단어를 치는 중에 누르면 사용자가 언어를 정한 것으로 보고 이 단어에서는 치는 중에 바꾸지 않음
        userToggled = true
        switchedEarly = false
        let new = render(keys, mode)
        let edit = Self.diff(shown, new)
        shown = new
        return edit.delete == 0 && edit.insert.isEmpty ? nil : edit
    }

    /// 마지막 단어 고치기. 방금 바뀐 단어면 되돌리고, 바뀌지 않고 끝난 단어면 반대 언어로 바꿈.
    /// 어느 쪽이든 기억해서 다음부터 그대로 함. 단어를 치는 중이면 한/영 키와 같음.
    public func fixLast() -> Edit? {
        afterEnglish = false
        learnedByRevert = false
        if let u = undo {
            endCompound()
            return undoLast(u, learn: true)
        }
        redo = nil
        if let f = finished {
            finished = nil
            endCompound()
            let lang = f.lang.other
            let target = Self.join(f.parts.map { render($0, lang) }, f.seps)
            keptAsTyped.remove(f.key)
            convertWords[f.key] = lang
            undo = Undo(key: f.key, mode: f.lang, delete: target.count + f.end.count, insert: f.shown + f.end,
                        back: target + f.end, backMode: lang)
            mode = lang
            return Self.diff(f.shown + f.end, target + f.end)
        }
        guard !keys.isEmpty else { return nil }
        fixedWhileTyping = true
        return toggle()
    }
}
