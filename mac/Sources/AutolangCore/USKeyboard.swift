// macOS ANSI(US) 자판의 가상 키 코드. 입력 소스가 ABC일 때 키 코드와 글자가 이 표대로 대응함.

public enum USKeyboard {
    public static let space: UInt16 = 49
    public static let returnKey: UInt16 = 36
    public static let tab: UInt16 = 48
    public static let delete: UInt16 = 51
    public static let escape: UInt16 = 53
    public static let leftArrow: UInt16 = 123
    public static let rightArrow: UInt16 = 124
    public static let downArrow: UInt16 = 125
    public static let upArrow: UInt16 = 126
    public static let rightCommand: UInt16 = 54
    public static let capsLock: UInt16 = 57

    /// 소문자 글자 -> 키 코드
    public static let letters: [Character: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46,
    ]
    public static let codeToLetter: [UInt16: Character] = Dictionary(uniqueKeysWithValues: letters.map { ($1, $0) })

    /// 숫자 키 코드 -> 숫자. 윗줄과 숫자 키패드 (Shift를 누르면 기호라서 부르는 쪽이 거름)
    public static let codeToDigit: [UInt16: Character] = [
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        82: "0", 83: "1", 84: "2", 85: "3", 86: "4", 87: "5", 88: "6", 89: "7", 91: "8", 92: "9",
    ]

    /// 영문자가 아닌 글자 중 벤치마크에서 치는 것
    public static let punctuation: [Character: (code: UInt16, shift: Bool)] = [
        ".": (47, false), ",": (43, false), "/": (44, false), "?": (44, true), "!": (18, true), "-": (27, false),
        "_": (27, true), ":": (41, true), ";": (41, false), "@": (19, true),
    ]

    /// 글자를 (키 코드, Shift 필요 여부)로 바꿈. 영문자와 punctuation만 다룸.
    public static func key(for ch: Character) -> (code: UInt16, shift: Bool)? {
        if let code = letters[ch] { return (code, false) }
        if let k = punctuation[ch] { return k }
        let lower = Character(ch.lowercased())
        if lower != ch, let code = letters[lower] { return (code, true) }
        return nil
    }
}
