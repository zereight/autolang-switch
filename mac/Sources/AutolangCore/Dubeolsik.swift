// 두벌식 영타 <-> 한글 변환. autolang/engine.py와 같은 규칙임.

public enum Dubeolsik {
    static let lower: [Character: Character] = Dictionary(
        uniqueKeysWithValues: zip("qwertyuiopasdfghjklzxcvbnm", "ㅂㅈㄷㄱㅅㅛㅕㅑㅐㅔㅁㄴㅇㄹㅎㅗㅓㅏㅣㅋㅌㅊㅍㅠㅜㅡ"))
    static let shift: [Character: Character] = [
        "Q": "ㅃ", "W": "ㅉ", "E": "ㄸ", "R": "ㄲ", "T": "ㅆ", "O": "ㅒ", "P": "ㅖ",
    ]

    public static let keyToJamo: [Character: Character] = {
        var map = lower
        for (k, v) in shift { map[k] = v }
        for (k, v) in lower {
            let upper = Character(k.uppercased())
            if shift[upper] == nil { map[upper] = v }
        }
        return map
    }()

    // 같은 자모가 소문자/대문자로 중복될 때는 소문자 키를 우선함
    public static let jamoToKey: [Character: Character] = {
        var map: [Character: Character] = [:]
        for (k, v) in keyToJamo where map[v] == nil || k.isLowercase {
            map[v] = k
        }
        return map
    }()

    static let cho = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    static let jung = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
    static let jong: [Character?] = [nil] + Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ").map { $0 }

    static let choIndex = Dictionary(uniqueKeysWithValues: cho.enumerated().map { ($1, $0) })
    static let jungIndex = Dictionary(uniqueKeysWithValues: jung.enumerated().map { ($1, $0) })
    static let jongIndex: [Character: Int] = Dictionary(
        uniqueKeysWithValues: jong.enumerated().compactMap { i, c in c.map { ($0, i) } })

    static let compoundVowel: [String: Character] = [
        "ㅗㅏ": "ㅘ", "ㅗㅐ": "ㅙ", "ㅗㅣ": "ㅚ", "ㅜㅓ": "ㅝ", "ㅜㅔ": "ㅞ", "ㅜㅣ": "ㅟ", "ㅡㅣ": "ㅢ",
    ]
    static let compoundFinal: [String: Character] = [
        "ㄱㅅ": "ㄳ", "ㄴㅈ": "ㄵ", "ㄴㅎ": "ㄶ", "ㄹㄱ": "ㄺ", "ㄹㅁ": "ㄻ", "ㄹㅂ": "ㄼ",
        "ㄹㅅ": "ㄽ", "ㄹㅌ": "ㄾ", "ㄹㅍ": "ㄿ", "ㄹㅎ": "ㅀ", "ㅂㅅ": "ㅄ",
    ]
    static let splitVowel: [Character: [Character]] = Dictionary(
        uniqueKeysWithValues: compoundVowel.map { ($1, Array($0)) })
    static let splitFinal: [Character: [Character]] = Dictionary(
        uniqueKeysWithValues: compoundFinal.map { ($1, Array($0)) })

    static func syllable(_ c: Character, _ v: Character, _ f: Character?) -> Character {
        let code = 0xAC00 + (choIndex[c]! * 21 + jungIndex[v]!) * 28 + (f.map { jongIndex[$0]! } ?? 0)
        return Character(Unicode.Scalar(UInt32(code))!)
    }

    public static func compose(_ jamos: [Character]) -> String {
        var out = ""
        var c: Character?
        var v: Character?
        var f: Character?

        func flush() {
            if let c, let v {
                out.append(syllable(c, v, f))
            } else if let c {
                out.append(c)
            } else if let v {
                out.append(v)
            }
            c = nil; v = nil; f = nil
        }

        for j in jamos {
            if jungIndex[j] != nil {
                if c == nil && v == nil {
                    out.append(j)
                } else if v == nil {
                    v = j
                } else if f == nil {
                    if let merged = compoundVowel[String([v!, j])] {
                        v = merged
                    } else {
                        flush()
                        out.append(j)
                    }
                } else {
                    let keep: Character?
                    let move: Character
                    if let parts = splitFinal[f!] {
                        keep = parts[0]; move = parts[1]
                    } else {
                        keep = nil; move = f!
                    }
                    f = keep
                    flush()
                    c = move; v = j
                }
            } else if choIndex[j] != nil || jongIndex[j] != nil {
                if c == nil && v == nil {
                    c = j
                } else if v == nil {
                    flush()
                    c = j
                } else if f == nil {
                    if jongIndex[j] != nil {
                        f = j
                    } else {
                        flush()
                        c = j
                    }
                } else if let merged = compoundFinal[String([f!, j])] {
                    f = merged
                } else {
                    flush()
                    c = j
                }
            } else {
                flush()
                out.append(j)
            }
        }
        flush()
        return out
    }

    /// Shift를 못 뗀 채 이어 친 글자를 소문자로 되돌림. autolang/engine.py의 unstick_shift와 같은 규칙임.
    ///
    /// 두벌식에서 Shift가 다른 자모를 내는 키는 QWERTOP뿐이라, 쌍자음을 치고 Shift가 눌린 채 이어 치면 나머지 글자가
    /// 대문자로 나옴 (`내꺼`=soRj가 soRJ로). 나머지 키는 Shift를 눌러도 같은 자모라서 한글로 읽는 결과는 그대로임.
    /// QWERTOP 대문자에서 시작해 이어진 대문자만 되돌림. `JSON`, `GitHub`처럼 다른 대문자로 시작하면 그대로 둠.
    /// 소문자가 하나도 없는 토큰(TLS, TODO)은 Shift가 걸린 게 아니라 약어나 CapsLock이므로 되돌리지 않음.
    public static func unstickShift(_ keys: String) -> String {
        guard keys.contains(where: { ("a"..."z").contains($0) }) else { return keys }
        var out = ""
        var held = false
        for ch in keys {
            if shift[ch] != nil {
                held = true
                out.append(ch)
            } else if held && ("A"..."Z").contains(ch) {
                out.append(contentsOf: ch.lowercased())
            } else {
                held = false
                out.append(ch)
            }
        }
        return out
    }

    /// 영문 키 입력을 두벌식 한글로 조합함. 매핑에 없는 문자는 그대로 둠.
    public static func toHangul(_ keys: String) -> String {
        var out = ""
        var buf: [Character] = []
        for ch in keys {
            if let j = keyToJamo[ch] {
                buf.append(j)
            } else {
                if !buf.isEmpty {
                    out += compose(buf)
                    buf = []
                }
                out.append(ch)
            }
        }
        if !buf.isEmpty { out += compose(buf) }
        return out
    }

    static func decompose(_ ch: Character) -> [Character] {
        guard let s = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return [ch] }
        let code = Int(s.value) - 0xAC00
        guard 0 <= code && code < 11172 else { return [ch] }
        let (ci, rest) = code.quotientAndRemainder(dividingBy: 21 * 28)
        let (vi, fi) = rest.quotientAndRemainder(dividingBy: 28)
        var jamos = [cho[ci]]
        jamos += splitVowel[jung[vi]] ?? [jung[vi]]
        if fi > 0, let f = jong[fi] {
            jamos += splitFinal[f] ?? [f]
        }
        return jamos
    }

    /// 한글을 두벌식 영문 키 입력으로 되돌림.
    public static func toKeys(_ text: String) -> String {
        var out = ""
        for ch in text {
            for j in decompose(ch) {
                let parts = splitVowel[j] ?? splitFinal[j] ?? [j]
                for p in parts { out.append(jamoToKey[p] ?? p) }
            }
        }
        return out
    }
}
