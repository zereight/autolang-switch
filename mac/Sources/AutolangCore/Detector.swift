import Foundation

public enum InputMode: String, Sendable {
    case en, ko

    public var other: InputMode { self == .en ? .ko : .en }
}

public struct Prediction: Sendable, Equatable {
    public let keys: String
    public let mode: InputMode
    public let hangul: String
    /// 사용자가 한국어를 의도했을 확률
    public let pKo: Double
    public let intended: InputMode

    public var shouldSwitch: Bool { intended != mode }
    public var text: String { intended == .ko ? hangul : keys }
}

final class TreeNode: Decodable, @unchecked Sendable {
    let counts: [Int]  // [EN, KO] 학습 샘플 수
    let feature: Int?
    let threshold: Double?
    let left: TreeNode?
    let right: TreeNode?

    func probability(_ x: [Double]) -> Double {
        var node = self
        while let f = node.feature, let t = node.threshold, let l = node.left, let r = node.right {
            node = x[f] <= t ? l : r
        }
        // 표본이 적은 잎은 0.5 쪽으로 당김 (라플라스 평활화)
        return Double(node.counts[1] + 1) / Double(node.counts[0] + node.counts[1] + 2)
    }
}

/// autolang/detector.py가 저장한 models/detector.json을 읽어 같은 판정을 냄.
public final class Detector: @unchecked Sendable {
    public static let featureNames = [
        "mode_ko", "length", "en_lp", "ko_lp", "lp_diff", "jamo_ratio", "syl_lp", "upper_nonshift", "consonant_only",
    ]

    public static let prefixFeatureNames = [
        "mode_ko", "length", "en_lp_open", "ko_lp_open", "lp_diff_open", "syl_lp_open", "inner_loose_ratio",
        "inner_loose_vowels", "english_prefix", "upper_nonshift",
    ]

    struct Payload: Decodable {
        let features: [String]
        let switchAt: Double
        let tree: TreeNode
        let lms: Models
        let lexicon: Lexicon?
        let prefix: PrefixPayload?

        enum CodingKeys: String, CodingKey {
            case features, tree, lms, lexicon, prefix
            case switchAt = "switch_at"
        }
    }

    /// 치는 중 바꾸기용 앞부분 트리 (autolang/prefix.py). 예전 모델 파일에는 없음
    struct PrefixPayload: Decodable {
        let features: [String]
        let tree: TreeNode
        let switchAt: Double
        let revertAt: Double

        enum CodingKeys: String, CodingKey {
            case features, tree
            case switchAt = "switch_at"
            case revertAt = "revert_at"
        }
    }

    struct Models: Decodable {
        let enKeys: CharNgram
        let koKeys: CharNgram
        let koSyllables: CharNgram

        enum CodingKeys: String, CodingKey {
            case enKeys = "en_keys"
            case koKeys = "ko_keys"
            case koSyllables = "ko_syllables"
        }
    }

    public enum LoadError: Error {
        case featureMismatch([String])
    }

    let lms: Models
    let root: TreeNode
    /// 반대 모드일 확률이 이 값 이상일 때만 바꿈
    public let switchAt: Double
    /// 영어 + 조사 분리, 한글 모드 영어 단어 판정에 쓰는 사전. 모델 파일에 없으면 nil
    public let lexicon: Lexicon?
    let prefixRoot: TreeNode?
    /// 앞부분이 반대 언어일 확률이 이 값 이상이면 치는 중에 바꿈
    public let prefixSwitchAt: Double
    /// 치는 중에 바꾼 단어는, 단어 끝에서 처음 언어일 확률이 이 값 이상일 때만 되돌림
    public let revertAt: Double
    /// 앞부분 트리가 있어서 치는 중 바꾸기를 할 수 있는지
    public var supportsTypingSwitch: Bool { prefixRoot != nil }

    public init(data: Data) throws {
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard payload.features == Self.featureNames else { throw LoadError.featureMismatch(payload.features) }
        if let pre = payload.prefix, pre.features != Self.prefixFeatureNames { throw LoadError.featureMismatch(pre.features) }
        lms = payload.lms
        root = payload.tree
        switchAt = payload.switchAt
        lexicon = payload.lexicon
        prefixRoot = payload.prefix?.tree
        prefixSwitchAt = payload.prefix?.switchAt ?? 1.0
        revertAt = payload.prefix?.revertAt ?? 0.8
    }

    public convenience init(contentsOf url: URL) throws {
        try self.init(data: Data(contentsOf: url))
    }

    // 두벌식에서 Shift가 다른 자모를 내는 키
    static let koShift: Set<Character> = Set("QWERTOP")

    static func isLooseJamo(_ c: Character) -> Bool { ("\u{3131}"..."\u{3163}").contains(c) }
    static func isLooseConsonant(_ c: Character) -> Bool { ("\u{3131}"..."\u{314E}").contains(c) }

    public func features(_ keys: String, mode: InputMode) -> [Double] {
        let ko = Dubeolsik.toHangul(keys)
        let enLp = lms.enKeys.avgLogprob(keys.lowercased())
        let koLp = lms.koKeys.avgLogprob(keys)
        let koScalars = ko.unicodeScalars.count
        let loose = ko.filter(Self.isLooseJamo).count
        return [
            mode == .ko ? 1 : 0,
            Double(keys.unicodeScalars.count),
            enLp,
            koLp,
            koLp - enLp,
            Double(loose) / Double(max(koScalars, 1)),
            lms.koSyllables.avgLogprob(ko),
            Double(keys.filter { $0.isUppercase && !Self.koShift.contains($0) }.count),
            !ko.isEmpty && ko.allSatisfy(Self.isLooseConsonant) ? 1 : 0,
        ]
    }

    /// 치는 중인 앞부분의 특징. autolang/features.py의 extract_prefix와 같은 계산임
    public func prefixFeatures(_ keys: String, mode: InputMode) -> [Double] {
        let ko = Array(Dubeolsik.toHangul(keys))
        let enLp = lms.enKeys.avgLogprob(keys.lowercased(), end: false)
        let koLp = lms.koKeys.avgLogprob(keys, end: false)
        let inner = ko.dropLast()
        let loose = inner.filter(Self.isLooseJamo).count
        let vowels = inner.filter { Self.isLooseJamo($0) && !Self.isLooseConsonant($0) }.count
        return [
            mode == .ko ? 1 : 0,
            Double(keys.unicodeScalars.count),
            enLp,
            koLp,
            koLp - enLp,
            lms.koSyllables.avgLogprob(String(ko), end: false),
            Double(loose) / Double(max(inner.count, 1)),
            Double(vowels),
            lexicon?.englishPrefix(keys) == true ? 1 : 0,
            Double(keys.filter { $0.isUppercase && !Self.koShift.contains($0) }.count),
        ]
    }

    /// 치는 중인 앞부분이 한국어일 확률. 앞부분 트리가 없으면 nil
    public func prefixPKo(_ keys: String, mode: InputMode) -> Double? {
        prefixRoot?.probability(prefixFeatures(keys, mode: mode))
    }

    public func predict(_ keys: String, mode: InputMode) -> Prediction {
        var p = root.probability(features(keys, mode: mode))
        // 쌍자음 뒤에 Shift가 눌린 채 이어 친 글자(soRJ)는 대문자 약어처럼 보여 영어로 기움.
        // Shift를 뗀 키(soRj)로도 판정해서 한국어 쪽이 더 높으면 그 값을 씀
        let released = Dubeolsik.unstickShift(keys)
        if released != keys { p = max(p, root.probability(features(released, mode: mode))) }
        let pOther = mode == .ko ? 1 - p : p
        let intended = pOther >= switchAt ? mode.other : mode
        return Prediction(keys: keys, mode: mode, hangul: Dubeolsik.toHangul(keys), pKo: p, intended: intended)
    }
}
