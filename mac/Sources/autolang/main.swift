import AutolangCore
import Foundation

// autolang [--model PATH] [--mode en|ko] keys...
// autolang [--model PATH] verify GOLDEN.json   (Python 결과와 같은지 확인)
// autolang [--model PATH] [--mode en|ko] [--typing-switch on] type "키 입력 문장"   (키를 입력칸처럼 흘려서 결과 글자를 보여 줌)
// autolang [--model PATH] batch INPUT.tsv   (줄마다 "모드<탭>키 입력 문장"을 흘려서 "끝난 모드<탭>결과 글자"를 출력)
// autolang [--model PATH] [--typing-switch on] batch < 줄마다 "모드<TAB>키"   (scripts/eval_typing_switch.py가 씀)
//   줄마다 "결과<TAB>치는 중에 바꾼 키 수(없으면 0)<TAB>단어 끝의 모드"를 출력함

func usage() -> Never {
    FileHandle.standardError.write(Data("usage: autolang [--model PATH] [--mode en|ko] keys... | verify GOLDEN.json | type TEXT | batch INPUT.tsv\n".utf8))
    exit(2)
}

var args = Array(CommandLine.arguments.dropFirst())
var modelPath = "models/detector.json"
var modes: [InputMode] = [.en, .ko]
var typingSwitch = false
var typingMinKeys = 3
while let first = args.first, first.hasPrefix("--") {
    args.removeFirst()
    guard let value = args.first else { usage() }
    args.removeFirst()
    switch first {
    case "--model": modelPath = value
    case "--mode": modes = [InputMode(rawValue: value) ?? { usage() }()]
    case "--typing-switch": typingSwitch = value == "on"
    case "--typing-min-keys": typingMinKeys = Int(value) ?? typingMinKeys
    default: usage()
    }
}

let detector = try Detector(contentsOf: URL(fileURLWithPath: modelPath))

if args.first == "verify" {
    guard args.count == 2 else { usage() }
    struct Case: Decodable {
        let keys: String
        let mode: String
        let hangul: String
        let p_ko: Double
        let intended: String
        let features: [Double]
        // 사전 규칙 (모델에 사전이 있을 때만)
        let split: SplitCase?
        let english_only: Bool?
        let short_korean: Bool?
        let short_english: Bool?
        let context_word: Bool?
        let english_alnum: Bool?
        let english_shape: Bool?
        let english_acronym: Bool?
        // 치는 중 바꾸기 (모델에 앞부분 트리가 있을 때만)
        let prefix_p_ko: Double?
        let prefix_features: [Double]?
        let english_prefix: Bool?
        let stem_partial_tail: Bool?
    }
    struct SplitCase: Decodable {
        let stem: String
        let tail: String
    }
    let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
    var mismatches = 0
    var lexiconMismatches = 0
    var lexiconSplits = 0
    var lexiconEnglish = 0
    var lexiconShort = 0
    var lexiconShortEn = 0
    var lexiconShape = 0
    var lexiconAcronym = 0
    var prefixCases = 0
    var prefixMismatches = 0
    var maxFeatureDiff = 0.0
    for c in cases {
        let mode = InputMode(rawValue: c.mode)!
        let p = detector.predict(c.keys, mode: mode)
        if let lexicon = detector.lexicon, let wantOnly = c.english_only {
            let sp = lexicon.split(c.keys, mode: mode) { detector.predict($0, mode: $1) }
            let only = lexicon.englishOnly(c.keys, mode: mode)
            let short = lexicon.shortKorean(c.keys, mode: mode)
            let shortEn = lexicon.shortEnglish(c.keys, mode: mode)
            let ctxWord = lexicon.isContextWord(c.keys, mode: mode)
            let alnum = lexicon.englishAlnum(c.keys, mode: mode)
            let shape = lexicon.englishShape(c.keys, mode: mode) { detector.predict($0, mode: $1) }
            let acronym = lexicon.englishAcronym(c.keys, mode: mode)
            if shape { lexiconShape += 1 }
            if acronym { lexiconAcronym += 1 }
            if short { lexiconShort += 1 }
            if shortEn { lexiconShortEn += 1 }
            if sp != nil { lexiconSplits += 1 }
            if only { lexiconEnglish += 1 }
            if sp?.stem != c.split?.stem || sp?.tail != c.split?.tail || only != wantOnly || short != (c.short_korean ?? short) || shortEn != (c.short_english ?? shortEn)
                || ctxWord != (c.context_word ?? ctxWord) || alnum != (c.english_alnum ?? alnum)
                || shape != (c.english_shape ?? shape) || acronym != (c.english_acronym ?? acronym) {
                lexiconMismatches += 1
                if lexiconMismatches <= 10 {
                    print("lexicon mismatch \(c.keys) [\(c.mode)]: swift \(sp.map { "\($0.stem)|\($0.tail)" } ?? "-") \(only) / python \(c.split.map { "\($0.stem)|\($0.tail)" } ?? "-") \(wantOnly)")
                }
            }
        }
        for (a, b) in zip(detector.features(c.keys, mode: mode), c.features) { maxFeatureDiff = max(maxFeatureDiff, abs(a - b)) }
        if let want = c.prefix_p_ko {
            prefixCases += 1
            for (a, b) in zip(detector.prefixFeatures(c.keys, mode: mode), c.prefix_features ?? []) { maxFeatureDiff = max(maxFeatureDiff, abs(a - b)) }
            let lex = detector.lexicon
            if detector.prefixPKo(c.keys, mode: mode) != want || lex?.englishPrefix(c.keys) != c.english_prefix
                || lex?.stemWithPartialTail(c.keys) != c.stem_partial_tail {
                prefixMismatches += 1
                if prefixMismatches <= 10 {
                    print("prefix mismatch \(c.keys) [\(c.mode)]: swift \(detector.prefixPKo(c.keys, mode: mode) ?? -1) / python \(want)")
                }
            }
        }
        if p.hangul != c.hangul || p.pKo != c.p_ko || p.intended.rawValue != c.intended {
            mismatches += 1
            if mismatches <= 10 {
                print("mismatch \(c.keys) [\(c.mode)]: swift \(p.hangul) \(p.pKo) \(p.intended) / python \(c.hangul) \(c.p_ko) \(c.intended)")
            }
        }
    }
    print("cases=\(cases.count) mismatches=\(mismatches) max_feature_diff=\(maxFeatureDiff)")
    print("lexicon: splits=\(lexiconSplits) english_only=\(lexiconEnglish) short_korean=\(lexiconShort) short_english=\(lexiconShortEn) english_shape=\(lexiconShape) english_acronym=\(lexiconAcronym) mismatches=\(lexiconMismatches)")
    print("prefix: cases=\(prefixCases) mismatches=\(prefixMismatches)")
    exit(mismatches == 0 && lexiconMismatches == 0 && prefixMismatches == 0 ? 0 : 1)
}

/// 키 입력 문장을 입력칸처럼 흘려서 결과 글자와 끝난 모드를 돌려줌. 실제 앱의 Session과 같은 경로를 탐
func typeThrough(_ text: String, mode: InputMode) -> (String, InputMode) {
    // 공백, 문장부호는 단어 끝으로, 나머지는 영문자 키로 침
    let session = Session(mode: mode, detector: detector)
    session.typingSwitch = typingSwitch
    session.typingSwitchMinKeys = typingMinKeys
    var field = ""
    for ch in text {
        let input: KeyInput = " .,\n/-_".contains(ch) ? .boundary(String(ch)) : .letter(ch)
        let r = session.handle(input)
        if let e = r.edit {
            field.removeLast(min(e.delete, field.count))
            field += e.insert
        }
        if !r.swallow || r.repost {
            switch input {
            case .boundary(let t): field += t
            case .letter(let l): field.append(l)
            default: break
            }
        }
    }
    return (field, session.mode)
}

if args.first == "type" {
    let (field, mode) = typeThrough(args.dropFirst().joined(separator: " "), mode: modes.first!)
    print("\(field)   [mode \(mode.rawValue)]")
    exit(0)
}

if args.first == "batch" && args.count == 2 {
    // 한 줄에 "모드<탭>키 입력 문장" 하나. 줄마다 "끝난 모드<탭>결과 글자"를 출력함 (scripts/eval_roundtrip.py가 씀)
    let text = try String(contentsOf: URL(fileURLWithPath: args[1]), encoding: .utf8)
    for line in text.split(separator: "\n", omittingEmptySubsequences: false) where !line.isEmpty {
        let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, let mode = InputMode(rawValue: String(parts[0])) else { usage() }
        let (field, end) = typeThrough(String(parts[1]), mode: mode)
        print("\(end.rawValue)\t\(field)")
    }
    exit(0)
}

if args.first == "batch" {
    // 사례마다 새 Session으로 키를 치고 공백으로 끝냄. 치는 중에 바꾼 시점도 적음
    var out = ""
    while let line = readLine() {
        let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard cols.count == 2, let mode = InputMode(rawValue: String(cols[0])) else { continue }
        let session = Session(mode: mode, detector: detector)
        session.typingSwitch = typingSwitch
        session.typingSwitchMinKeys = typingMinKeys
        var field = ""
        var earlyAt = 0
        var typed = 0
        func apply(_ input: KeyInput) {
            let before = session.typingSwitchCount
            let r = session.handle(input)
            if let e = r.edit {
                field.removeLast(min(e.delete, field.count))
                field += e.insert
            }
            if !r.swallow || r.repost {
                switch input {
                case .boundary(let t): field += t
                case .letter(let l): field.append(l)
                default: break
                }
            }
            if session.typingSwitchCount > before { earlyAt = typed }
        }
        for ch in cols[1] {
            typed += 1
            apply(" .,/-_".contains(ch) ? .boundary(String(ch)) : .letter(ch))
        }
        apply(.boundary(" "))
        out += "\(field.trimmingCharacters(in: .whitespaces))\t\(earlyAt)\t\(session.mode.rawValue)\n"
    }
    FileHandle.standardOutput.write(Data(out.utf8))
    exit(0)
}

for mode in modes {
    for keys in args {
        let p = detector.predict(keys, mode: mode)
        let shown = mode == .ko ? p.hangul : keys
        let action = p.shouldSwitch ? "switch -> \(p.text)" : "keep"
        var note = ""
        if let lexicon = detector.lexicon {
            if let sp = lexicon.split(keys, mode: mode, predict: { detector.predict($0, mode: $1) }) {
                note = "  [lexicon: \(sp.stem) + \(sp.text.dropFirst(sp.stem.count)) -> \(sp.text)]"
            } else if lexicon.englishOnly(keys, mode: mode) {
                note = "  [lexicon: english word -> \(keys)]"
            } else if lexicon.shortKorean(keys, mode: mode) {
                note = "  [lexicon: short korean word -> \(Dubeolsik.toHangul(keys))]"
            } else if lexicon.shortEnglish(keys, mode: mode) {
                note = "  [lexicon: short english word -> \(keys)]"
            } else if lexicon.englishShape(keys, mode: mode, predict: { detector.predict($0, mode: $1) }) {
                note = "  [lexicon: english shape -> \(keys)]"
            }
        }
        print("[\(mode.rawValue)] \(shown)  P(KO)=\(String(format: "%.3f", p.pKo))  \(action)\(note)")
    }
}
