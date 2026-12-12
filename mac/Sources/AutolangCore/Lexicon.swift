// 영어 사전과 조사/어미 목록으로 결정 트리가 못 하는 두 경우를 판정함. autolang/lexicon.py와 같은 계산이고,
// 상수는 모두 models/detector.json의 "lexicon"에서 읽음. scripts/export_golden.py의 정답 파일로 맞춰 봄.
//
// 1. 영어 단어 + 한국어 꼬리 (`low가`, `API를`): 토큰 끝이 조사/어미의 영타이고 앞부분이 영어 사전 단어이면
//    앞은 영어, 뒤는 한글로 나눔. 토큰 하나를 한 언어로만 바꾸는 트리로는 `low가`가 나올 수 없음.
// 2. 한글 모드로 친 짧은 영어 단어 (`ㅣㅐㅈ`=low, `ㅔㅑ`=pi): 한글로 읽으면 낱모음이 남고 채팅 자모가 아니면 영어로 바꿈.
// 3. 영문 모드로 친 짧은 한국어 단어 (`dh`=오, `soRj`=내꺼): 철자로 구분할 수 없어서 한국어/영어 상대 빈도로 고른 키 목록(short_ko)에 있으면 바꿈. 채팅 자모(`zz`=ㅋㅋ, `gg`=ㅎㅎ)도 같은 목록에 들어 있음.
//    Shift가 이어진 채 친 키(soRJ)는 Shift를 뗀 키로 찾음.
// 6. 한글 모드로 친 영어 + 숫자 토큰 (`e2e`=ㄷ2ㄷ, `k8s`=ㅏ8ㄴ): 숫자로 나눈 조각이 모두 한글로 읽으면 낱자모가 남는 영어 모양이면 영어로 되돌림.
//    한 글자 조각은 채팅 자모로 막지 않고 두 글자 이상인 조각만 막음 (autolang/lexicon.py의 english_alnum).
// 7. 한글 모드로 친, 사전에 없는 영어 모양 토큰 (`libobjc`=ㅣㅑㅠㅐㅠㅓㅊ): 트리가 영어 쪽으로 기울었고(shape_p_en_min) 한글로 읽으면
//    절반 이상이 낱자모이며, ㅠㅜㅡ가 아닌 낱모음이 있고 같은 글자가 이어지지 않으면 영어로 되돌림 (autolang/lexicon.py의 english_shape).
// 4. 한글 모드로 친 짧은 영어 단어 (`ci`=챠, `the`=솓): 한글로 읽은 것이 한국어 목록에 없고 영어 자막에서 흔한 키(short_en)이면 영어로 되돌림.
//    영어로 되돌리고 모드도 영어로 넘어감 (한글 모드로 친 영어 문장의 다음 단어부터 영어로 쳐지게).
// 7. 영어 단어 바로 뒤에 띄어쓰기 없이 붙은 한국어 (`ci다돌면`, `PR올리고`): 1번과 같은 분리인데 꼬리가 조사/어미 목록에 없음.
//    꼬리는 한글로 읽으면 온전한 음절이고 트리의 P(KO)가 아주 높아야 하고, 앞부분은 한국어 어절의 시작으로 드물어야 함 (free_stems).
//    1번으로 안 나뉠 때만 씀 (autolang/lexicon.py의 free_split).
// 8. 개발 약어 (`css`=ㅊㄴㄴ, `sql`=ㄴ비, `dns`=운, `SQL`=ㄴ삐): 약어 목록(devAbbr)은 영어 사전에 들어 있고, 낱자음이 든 3키 읽기를 푸는 것은
//    consonantOnlyMinLen(모델 파일의 값 3)이 하고, 흔한 한국어 단어와 겹치지 않는 약어는 short_en에 들어 있음. 모든 글자를 대문자로 친
//    두 글자 이상의 토큰(THE, SQL, DNS)은 읽기가 달라지거나 한국어와 겹쳐도 영어로 봄 (shortEnglish).
// 5. 영어 단어 바로 뒤에 떨어져 온 조사와 부사 (`ci eh`=ci 도, `ci Eh`=ci 또): 대상 낱말(context_words)은 여기서 읽고 키가 한글로 읽은 결과로 맞춤.
//    앞 단어가 영어인지는 Session이 판단함.

import Foundation

public final class Lexicon: Decodable, @unchecked Sendable {
    let english: Set<String>
    let chat: Set<String>
    let tailKeys: Set<String>
    /// 영문 모드에서 한글로 바꿀 짧은 한국어 단어의 키 (dh=오). 예전 모델 파일에는 없음
    let shortKo: Set<String>
    /// 한글 모드에서 영어로 되돌릴 짧은 영어 단어의 키 (ci=챠, 소문자). 예전 모델 파일에는 없음
    let shortEn: Set<String>
    /// 영어 단어 바로 뒤에서 한글로 볼 낱말 (도, 로, 또). 예전 모델 파일에는 없음
    let contextWords: Set<String>
    /// 한글로 읽으면 온전한 음절이지만 한국어 어절의 시작으로는 드문 영어 단어의 키 (ci=챠, 소문자). 예전 모델 파일에는 없음
    let freeStems: Set<String>
    /// 대문자로 친 개발 약어(SQL, DNS)를 영어로 되돌릴 키 (소문자). 예전 모델 파일에는 없음
    let devAbbr: Set<String>
    let freeTailMinKeys: Int
    let freeTailPKoMin: Double
    let shortStems: Set<String>
    let minStem: Int
    let stemPKoMax: Double
    let enStemPKoMax: Double
    let consonantOnlyMinLen: Int
    /// 영어 모양 규칙의 트리 영어 확률 하한. nil이면 규칙을 쓰지 않음 (예전 모델 파일)
    let shapePEnMin: Double?
    let shapeMinKeys: Int
    let shapeJamoRatioMin: Double
    let chatVowels: Set<Character>
    /// 대문자 약어 규칙에서 약어로 볼 글자 수의 상한. nil이면 규칙을 쓰지 않음 (예전 모델 파일)
    let acronymMaxKeys: Int?
    /// 한글에서 Shift가 다른 자모를 내는 키. 약어 규칙이 이 글자만으로 된 토큰을 제외함
    static let koShiftKeys: Set<Character> = Set("QWERTOP")

    enum CodingKeys: String, CodingKey {
        case english, chat
        case tailKeys = "tail_keys"
        case shortKo = "short_ko"
        case shortEn = "short_en"
        case contextWords = "context_words"
        case freeStems = "free_stems"
        case devAbbr = "dev_abbr"
        case freeTailMinKeys = "free_tail_min_keys"
        case freeTailPKoMin = "free_tail_p_ko_min"
        case shortStems = "short_stems"
        case minStem = "min_stem"
        case stemPKoMax = "stem_p_ko_max"
        case enStemPKoMax = "en_stem_p_ko_max"
        case consonantOnlyMinLen = "consonant_only_min_len"
        case shapePEnMin = "shape_p_en_min"
        case shapeMinKeys = "shape_min_keys"
        case shapeJamoRatioMin = "shape_jamo_ratio_min"
        case chatVowels = "chat_vowels"
        case acronymMaxKeys = "acronym_max_keys"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        english = Set(try c.decode([String].self, forKey: .english))
        chat = Set(try c.decode([String].self, forKey: .chat))
        tailKeys = Set(try c.decode([String].self, forKey: .tailKeys))
        shortKo = Set(try c.decodeIfPresent([String].self, forKey: .shortKo) ?? [])
        shortEn = Set(try c.decodeIfPresent([String].self, forKey: .shortEn) ?? [])
        contextWords = Set(try c.decodeIfPresent([String].self, forKey: .contextWords) ?? [])
        freeStems = Set(try c.decodeIfPresent([String].self, forKey: .freeStems) ?? [])
        devAbbr = Set(try c.decodeIfPresent([String].self, forKey: .devAbbr) ?? [])
        freeTailMinKeys = try c.decodeIfPresent(Int.self, forKey: .freeTailMinKeys) ?? 6
        freeTailPKoMin = try c.decodeIfPresent(Double.self, forKey: .freeTailPKoMin) ?? 0.97
        shortStems = Set(try c.decode([String].self, forKey: .shortStems))
        minStem = try c.decode(Int.self, forKey: .minStem)
        stemPKoMax = try c.decode(Double.self, forKey: .stemPKoMax)
        enStemPKoMax = try c.decode(Double.self, forKey: .enStemPKoMax)
        consonantOnlyMinLen = try c.decode(Int.self, forKey: .consonantOnlyMinLen)
        shapePEnMin = try c.decodeIfPresent(Double.self, forKey: .shapePEnMin)
        shapeMinKeys = try c.decodeIfPresent(Int.self, forKey: .shapeMinKeys) ?? 3
        shapeJamoRatioMin = try c.decodeIfPresent(Double.self, forKey: .shapeJamoRatioMin) ?? 0.5
        chatVowels = Set(try c.decodeIfPresent(String.self, forKey: .chatVowels) ?? "ㅠㅜㅡ")
        acronymMaxKeys = try c.decodeIfPresent(Int.self, forKey: .acronymMaxKeys)
    }

    /// 테스트용
    public init(english: [String], chat: [String], tailKeys: [String], shortKo: [String] = [], shortEn: [String] = [],
                contextWords: [String] = [], shortStems: [String] = ["ui", "ux", "io"],
                minStem: Int = 3, stemPKoMax: Double = 0.5, enStemPKoMax: Double = 0.05, consonantOnlyMinLen: Int = 4,
                shapePEnMin: Double? = nil, acronymMaxKeys: Int? = nil,
                freeStems: [String] = [], freeTailMinKeys: Int = 6, freeTailPKoMin: Double = 0.97, devAbbr: [String] = []) {
        self.english = Set(english.map { $0.lowercased() })
        self.chat = Set(chat)
        self.tailKeys = Set(tailKeys)
        self.shortKo = Set(shortKo)
        self.shortEn = Set(shortEn)
        self.contextWords = Set(contextWords)
        self.freeStems = Set(freeStems)
        self.devAbbr = Set(devAbbr)
        self.freeTailMinKeys = freeTailMinKeys
        self.freeTailPKoMin = freeTailPKoMin
        self.shortStems = Set(shortStems)
        self.minStem = minStem
        self.stemPKoMax = stemPKoMax
        self.enStemPKoMax = enStemPKoMax
        self.consonantOnlyMinLen = consonantOnlyMinLen
        self.shapePEnMin = shapePEnMin
        self.shapeMinKeys = 3
        self.shapeJamoRatioMin = 0.5
        self.chatVowels = Set("ㅠㅜㅡ")
        self.acronymMaxKeys = acronymMaxKeys
    }

    public struct Split: Equatable, Sendable {
        /// 친 그대로 영어로 둘 앞부분 (키)
        public let stem: String
        /// 한글로 바꿀 꼬리 (키)
        public let tail: String

        public var text: String { stem + Dubeolsik.toHangul(tail) }
    }

    /// 영어 앞부분으로 볼 수 있는가. 한글로 읽었을 때 낱자모가 남으면 영어임 (온전한 한국어 단어에는 나오지 않는
    /// 모양이라 모드와 상관없음). 아니면 트리가 한국어 같다고 보지 않아야 함.
    func isStem(_ stem: String, mode: InputMode, predict: (String, InputMode) -> Prediction) -> Bool {
        let low = stem.lowercased()
        if acronymShape(stem) { return true }  // TC, QA: 사전에 없어도 약어이면 영어 앞부분
        guard english.contains(low) else { return false }
        if stem.unicodeScalars.count < minStem && !shortStems.contains(low) { return false }
        if Dubeolsik.toHangul(stem).contains(where: Detector.isLooseJamo) { return true }
        if mode == .en { return predict(stem, .en).pKo <= enStemPKoMax }
        return predict(stem, .ko).pKo <= stemPKoMax
    }

    /// 꼬리 하나이거나, 꼬리 둘을 이어 붙인 것(`까지해줘`=까지+해줘, 목록에 없는 조합)이면 참.
    func isTail(_ tail: String) -> Bool {
        if tailKeys.contains(tail) { return true }
        let chars = Array(tail)
        guard chars.count >= 2 else { return false }
        return (1..<chars.count).contains { j in
            tailKeys.contains(String(chars[..<j])) && tailKeys.contains(String(chars[j...]))
        }
    }

    /// 영어 앞부분 + 한국어 꼬리로 나눔. 가장 긴 앞부분을 고름. 토큰 전체가 영어 단어이면 나누지 않음.
    /// 영문 모드로 친 한국어(`싶은`=tlvdms)가 사전의 잡음 단어 tlv + 꼬리로 갈라지지 않게 앞부분이 영어처럼 보이는지 봄.
    public func split(_ keys: String, mode: InputMode, predict: (String, InputMode) -> Prediction) -> Split? {
        let chars = Array(keys)
        let n = chars.count
        if n < 3 || english.contains(keys.lowercased()) { return nil }
        var best: Split?
        // 한글 모드에서만 봄: 영문 모드는 오판이 적고(0.024%), 막으면 gpt를·cmd에서 같은 개발 용어가 안 나뉨
        let wholeSyllables = mode == .ko && Self.isSyllables(Dubeolsik.toHangul(keys))
        for i in 2..<n {
            let tail = String(chars[i...])
            guard isTail(tail) else { continue }
            let stem = String(chars[..<i])
            if isStem(stem, mode: mode, predict: predict), !(wholeSyllables && koreanStart(stem)) {
                best = Split(stem: stem, tail: tail)
            }
        }
        return best ?? freeSplit(chars, mode: mode, predict: predict)
    }

    /// 한글 모드로 친 토큰 전체가 온전한 한글로 읽힐 때, 앞부분이 흔한 한국어 어절의 시작으로 읽혀 나누면 안 되는가 (`믿을`=ale+을, `책을`=cor+을).
    /// 앞부분이 온전한 음절로 읽히고 freeStems(한국어 어절 시작으로 드문 영어 단어)에 없으면 참. 약어 모양(TC)과
    /// freeStems가 없는 예전 모델 파일에서는 거짓. autolang/lexicon.py의 korean_start와 같은 계산임
    func koreanStart(_ stem: String) -> Bool {
        if freeStems.isEmpty || acronymShape(stem) { return false }
        let hangul = Dubeolsik.toHangul(stem)
        guard Self.isSyllables(hangul) else { return false }
        let low = stem.lowercased()
        return !(freeStems.contains(low) && hangul == Dubeolsik.toHangul(low))
    }

    /// 온전한 한글 음절로만 된 글자 (낱자모가 없음)
    static func isSyllables(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) }
    }

    /// 꼬리가 조사가 아닌 분리(7번)에서 앞부분으로 볼 수 있는 영어 단어인가. keys는 앞부분과 꼬리를 이어 붙인 토큰 전체.
    func isFreeStem(_ stem: String, keys: String) -> Bool {
        guard stem.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        let hangul = Dubeolsik.toHangul(stem)
        let low = stem.lowercased()
        if Self.isSyllables(hangul) {
            // Shift로 읽기가 달라지는 키(The)는 목록을 고른 소문자 읽기와 다르므로 제외함
            return freeStems.contains(low) && hangul == Dubeolsik.toHangul(low)
        }
        // 낱자모가 남는 앞부분(pr=ㅔㄱ)은 채팅 자모나 반복이 아니고, 이어 붙여 읽어도 낱자모가 남을 때만
        let repeated = hangul.count >= 2 && Set(hangul).count == 1
        return !chat.contains(hangul) && !repeated && !Self.isSyllables(Dubeolsik.toHangul(keys))
    }

    /// 영어 앞부분 + 띄어쓰기 없이 붙은 한국어 (`ci다돌면`). 꼬리는 freeTailMinKeys키 이상이고, 한글로 읽으면 온전한 음절이며,
    /// 트리의 P(KO)가 freeTailPKoMin 이상이어야 함. 앞부분은 isStem과 isFreeStem을 모두 통과해야 함. 가장 긴 앞부분을 고름.
    func freeSplit(_ chars: [Character], mode: InputMode, predict: (String, InputMode) -> Prediction) -> Split? {
        let n = chars.count
        guard !freeStems.isEmpty, n - freeTailMinKeys >= 2 else { return nil }  // 예전 모델 파일(free_stems 없음)에서는 쓰지 않음
        let keys = String(chars)
        var best: Split?
        for i in 2...(n - freeTailMinKeys) {
            let stem = String(chars[..<i])
            let tail = String(chars[i...])
            if Self.isSyllables(Dubeolsik.toHangul(tail)), isFreeStem(stem, keys: keys),
               predict(tail, mode).pKo >= freeTailPKoMin, isStem(stem, mode: mode, predict: predict) {
                best = Split(stem: stem, tail: tail)
            }
        }
        return best
    }

    /// 한글 모드로 친 영어 사전 단어가 한글로 읽으면 낱모음이 남고 채팅 자모도 아니면 참.
    /// 낱자음만 남으면 채팅 약어(ㅅㄱ 같은)와 모양이 같아서 consonantOnlyMinLen 글자부터 바꿈.
    public func englishOnly(_ keys: String, mode: InputMode) -> Bool {
        guard mode == .ko, keys.unicodeScalars.count >= 2, english.contains(keys.lowercased()) else { return false }
        let hangul = Dubeolsik.toHangul(keys)
        let loose = hangul.filter(Detector.isLooseJamo)
        if loose.isEmpty { return false }
        if loose.allSatisfy(Detector.isLooseConsonant) && keys.unicodeScalars.count < consonantOnlyMinLen { return false }
        let repeated = hangul.count >= 2 && Set(hangul).count == 1
        return !chat.contains(hangul) && !repeated
    }

    /// 한글 모드로 친 영문자 토큰이 영어 모양이고 트리도 영어 쪽으로 기울었으면 참 (libobjc=ㅣㅑㅠㅐㅠㅓㅊ).
    /// autolang/lexicon.py의 english_shape과 같은 계산임.
    public func englishShape(_ keys: String, mode: InputMode, predict: (String, InputMode) -> Prediction) -> Bool {
        guard let minPEn = shapePEnMin, mode == .ko, keys.unicodeScalars.count >= shapeMinKeys,
              keys.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("A"..."Z").contains($0) }) else { return false }
        let hangul = Array(Dubeolsik.toHangul(keys))
        let loose = hangul.filter(Detector.isLooseJamo)
        if Double(loose.count) < shapeJamoRatioMin * Double(hangul.count) { return false }
        if !loose.contains(where: { $0 >= "ㅏ" && !chatVowels.contains($0) }) { return false }
        if zip(hangul, hangul.dropFirst()).contains(where: { $0 == $1 }) || chat.contains(String(hangul)) { return false }
        return 1 - predict(keys, mode).pKo >= minPEn
    }

    /// 대문자 약어 모양이면 참 (autolang/lexicon.py의 acronym_shape과 같은 계산). 모드와 상관없이 키만 봄.
    /// 모두 대문자(2~acronymMaxKeys글자)이고, 한글에서 Shift가 의미 없는 글자(QWERTOP 밖)가 하나 이상 있고, 같은 글자의 반복이 아니고
    /// 채팅 자모가 아니어야 함. QWERTOP로 시작하면 Shift가 이어진 한국어일 수 있어서, Shift를 뗀 읽기(첫 글자와 QWERTOP만 대문자로 둠)로도
    /// 낱자모가 남아야 함 (뒤의 QWERTOP는 대문자로 둔 읽기와 소문자로 바꾼 읽기 둘 다).
    public func acronymShape(_ keys: String) -> Bool {
        guard let maxKeys = acronymMaxKeys else { return false }
        let n = keys.unicodeScalars.count
        guard n >= 2, n <= maxKeys, keys.unicodeScalars.allSatisfy({ ("A"..."Z").contains($0) }) else { return false }
        if keys.allSatisfy({ Self.koShiftKeys.contains($0) }) || Set(keys).count == 1 { return false }
        if chat.contains(Dubeolsik.toHangul(keys)) { return false }
        guard let first = keys.first, Self.koShiftKeys.contains(first) else { return true }
        // 뒤의 QWERTOP 대문자는 진짜 Shift인지 이어진 Shift인지 알 수 없으므로 둘 다로 읽어 봄
        let keep = String(first) + keys.dropFirst().map { Self.koShiftKeys.contains($0) ? String($0) : $0.lowercased() }.joined()
        let lower = String(first) + keys.dropFirst().lowercased()
        return [keep, lower].allSatisfy { Dubeolsik.toHangul($0).contains(where: Detector.isLooseJamo) }
    }

    /// 한글 모드로 친 대문자 약어(TC=ㅆㅊ)이면 참. 영문 모드에서는 이미 영어로 보임.
    public func englishAcronym(_ keys: String, mode: InputMode) -> Bool {
        mode == .ko && acronymShape(keys)
    }

    /// 영어 단어를 정렬한 목록 (englishPrefix의 이진 탐색용)
    private lazy var sortedEnglish: [String] = english.sorted()
    /// 조사/어미 키의 모든 앞부분 (stemWithPartialTail용)
    private lazy var tailPrefixes: Set<String> = Set(tailKeys.flatMap { t in (1...t.count).map { String(t.prefix($0)) } })

    /// 영어 사전에 이 키(소문자)로 시작하는 단어가 있으면 참. autolang/lexicon.py의 english_prefix와 같은 계산임
    public func englishPrefix(_ keys: String) -> Bool {
        let low = keys.lowercased()
        // Python의 문자열 비교(코드 포인트 순)와 맞추려고 유니코드 스칼라 순으로 비교함
        var lo = 0, hi = sortedEnglish.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if Self.less(sortedEnglish[mid], low) { lo = mid + 1 } else { hi = mid }
        }
        return lo < sortedEnglish.count && sortedEnglish[lo].hasPrefix(low)
    }

    static func less(_ a: String, _ b: String) -> Bool {
        a.unicodeScalars.lexicographicallyPrecedes(b.unicodeScalars)
    }

    /// 앞부분이 영어 사전 단어이고 나머지가 조사/어미 키의 앞부분이면 참 (`githubd`=github + 에의 앞부분).
    /// autolang/lexicon.py의 stem_with_partial_tail과 같은 계산임
    public func stemWithPartialTail(_ keys: String) -> Bool {
        let chars = Array(keys)
        guard chars.count > 2 else { return false }
        let low = Array(keys.lowercased())
        guard low.count == chars.count else { return false }
        return (2..<chars.count).contains { i in
            guard tailPrefixes.contains(String(chars[i...])) else { return false }
            return (i >= minStem && english.contains(String(low[..<i]))) || acronymShape(String(chars[..<i]))
        }
    }

    /// 영문 모드로 친 짧은 한국어 단어(dh=오)이면 참. 한글 모드에서는 이미 한글로 보임.
    /// Shift가 이어진 채 친 키(soRJ)도 목록의 soRj로 찾음.
    public func shortKorean(_ keys: String, mode: InputMode) -> Bool {
        mode == .en && shortKo.contains(Dubeolsik.unstickShift(keys))
    }

    /// 한글 모드로 친 영어 + 숫자 토큰(e2e=ㄷ2ㄷ, k8s=ㅏ8ㄴ)이면 참. autolang/lexicon.py의 english_alnum과 같은 계산임.
    public func englishAlnum(_ keys: String, mode: InputMode) -> Bool {
        func isDigit(_ c: Character) -> Bool { c.isASCII && c.isWholeNumber }
        guard mode == .ko, let first = keys.first, first.isASCII, first.isLetter,
              keys.allSatisfy({ $0.isASCII && ($0.isLetter || isDigit($0)) }), keys.contains(where: isDigit) else { return false }
        for run in keys.split(whereSeparator: isDigit) {
            let key = String(run)
            let hangul = Dubeolsik.toHangul(key)
            if !hangul.contains(where: Detector.isLooseJamo) { return false }
            let repeated = hangul.count >= 2 && Set(hangul).count == 1
            if key.count > 1, chat.contains(hangul) || repeated { return false }
        }
        return true
    }

    /// 영문 모드로 친 키가 한글로 읽으면 도, 로, 또(eh, fh, Eh)이면 참. 앞 단어가 영어일 때만 한글로 바꾸는 것은 Session이 정함.
    public func isContextWord(_ keys: String, mode: InputMode) -> Bool {
        mode == .en && contextWords.contains(Dubeolsik.toHangul(keys))
    }

    /// 한글 모드로 친 짧은 영어 단어(ci=챠)이면 참. 영문 모드에서는 이미 영어로 보임.
    /// Shift로 읽기가 달라지는 키(The=쏟)는 목록을 고른 소문자 읽기와 다르므로 제외함 (CI, AND는 같은 읽기라 포함).
    public func shortEnglish(_ keys: String, mode: InputMode) -> Bool {
        guard mode == .ko else { return false }
        let low = keys.lowercased()
        if shortEn.contains(low) && Dubeolsik.toHangul(keys) == Dubeolsik.toHangul(low) { return true }
        // 모든 글자를 대문자로 친 두 글자 이상의 토큰(THE, SQL, DNS)은 읽기가 달라지거나 한국어와 겹쳐도 영어로 봄
        return keys.count >= 2 && keys.allSatisfy { $0.isASCII && $0.isUppercase } && (shortEn.contains(low) || devAbbr.contains(low))
    }
}
