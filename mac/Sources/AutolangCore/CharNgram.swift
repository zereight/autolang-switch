import Foundation

/// 보간 평활화를 적용한 문자 n-gram 언어 모델. autolang/lm.py가 학습한 표를 읽기만 함.
public struct CharNgram: Decodable, Sendable {
    public let order: Int
    public let lambdas: [Double]
    public let alpha: Double
    public let vocabSize: Int
    let grams: [[String: Int]]
    let contexts: [[String: Int]]

    enum CodingKeys: String, CodingKey {
        case order, lambdas, alpha, grams, contexts
        case vocabSize = "vocab_size"
    }

    /// 문자 하나당 평균 로그확률. Python과 같은 순서로 더해서 같은 값을 냄.
    /// end가 false면 끝 기호($)를 빼고 계산함 (치는 중인 단어의 앞부분용).
    public func avgLogprob(_ text: String, end: Bool = true) -> Double {
        // Python 문자열 색인과 맞추려고 유니코드 스칼라 단위로 자름
        let s = Array((String(repeating: "^", count: order - 1) + text + (end ? "$" : "")).unicodeScalars)
        var total = 0.0
        for i in (order - 1)..<s.count {
            var p = 0.0
            for m in 1...order {
                let g = String(String.UnicodeScalarView(s[(i - m + 1)...i]))
                let ctx = String(String.UnicodeScalarView(s[(i - m + 1)..<i]))
                let num = Double(grams[m][g] ?? 0) + alpha
                let den = Double(contexts[m][ctx] ?? 0) + alpha * Double(vocabSize)
                p += lambdas[m - 1] * num / den
            }
            total += log(p)
        }
        return total / Double(max(s.count - order + 1, 1))
    }
}
