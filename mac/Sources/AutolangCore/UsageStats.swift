import Foundation

/// 사용 통계. 횟수와 키 수만 세고, 입력한 글자나 단어는 담지 않음
public struct UsageStats: Equatable, Sendable {
    /// 자동으로 바꿔 준 단어 수 (되돌린 것은 뺌)
    public var converted = 0
    /// 바꿔 준 덕에 안 쳐도 된 키 수: 단어를 지우고(키 수) 한/영 키를 누르고(1) 다시 치는(키 수) 만큼
    public var savedKeys = 0
    /// 바뀐 단어를 되돌린 횟수
    public var reverted = 0
    /// 안 바뀐 단어를 마지막 단어 고치기로 직접 바꾼 횟수
    public var fixed = 0
    /// 세기 시작한 날 (yyyy-MM-dd)
    public var since = ""
    /// 오늘 날짜와 오늘 바꿔 준 단어 수
    public var day = ""
    public var dayConverted = 0

    /// 절약 시간을 어림할 때 쓰는 키 하나의 시간 (1분에 300타)
    public static let secondsPerKey = 0.2

    public init() {}

    public static func keysSaved(wordKeys: Int) -> Int { 2 * max(wordKeys, 0) + 1 }

    private mutating func roll(_ today: String) {
        if since.isEmpty { since = today }
        if day != today {
            day = today
            dayConverted = 0
        }
    }

    public mutating func recordConversion(wordKeys: Int, today: String) {
        roll(today)
        converted += 1
        dayConverted += 1
        savedKeys += Self.keysSaved(wordKeys: wordKeys)
    }

    /// 바뀐 단어를 되돌림: 바꿔 준 것으로 세지 않음
    public mutating func recordRevert(wordKeys: Int, today: String) {
        roll(today)
        reverted += 1
        converted = max(converted - 1, 0)
        dayConverted = max(dayConverted - 1, 0)
        savedKeys = max(savedKeys - Self.keysSaved(wordKeys: wordKeys), 0)
    }

    public mutating func recordFix(today: String) {
        roll(today)
        fixed += 1
    }

    public var savedSeconds: Double { Double(savedKeys) * Self.secondsPerKey }

    /// "1분 미만", "약 12분", "약 3시간 5분"
    public var savedTimeText: String {
        let minutes = Int((savedSeconds / 60).rounded())
        if minutes < 1 { return "1분 미만" }
        if minutes < 60 { return "약 \(minutes)분" }
        return minutes % 60 == 0 ? "약 \(minutes / 60)시간" : "약 \(minutes / 60)시간 \(minutes % 60)분"
    }

    /// 오늘 날짜로 넘어갔으면 오늘 횟수를 0으로 본 값
    public func dayConverted(today: String) -> Int { day == today ? dayConverted : 0 }

    // MARK: 저장

    public var dictionary: [String: Any] {
        ["converted": converted, "savedKeys": savedKeys, "reverted": reverted, "fixed": fixed,
         "since": since, "day": day, "dayConverted": dayConverted]
    }

    public init(dictionary d: [String: Any]) {
        converted = max(d["converted"] as? Int ?? 0, 0)
        savedKeys = max(d["savedKeys"] as? Int ?? 0, 0)
        reverted = max(d["reverted"] as? Int ?? 0, 0)
        fixed = max(d["fixed"] as? Int ?? 0, 0)
        since = d["since"] as? String ?? ""
        day = d["day"] as? String ?? ""
        dayConverted = max(d["dayConverted"] as? Int ?? 0, 0)
    }
}
