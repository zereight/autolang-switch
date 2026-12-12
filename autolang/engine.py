"""두벌식 영타 <-> 한글 변환 엔진."""

_LOWER = dict(zip(
    "qwertyuiopasdfghjklzxcvbnm",
    "ㅂㅈㄷㄱㅅㅛㅕㅑㅐㅔㅁㄴㅇㄹㅎㅗㅓㅏㅣㅋㅌㅊㅍㅠㅜㅡ",
))
_SHIFT = {"Q": "ㅃ", "W": "ㅉ", "E": "ㄸ", "R": "ㄲ", "T": "ㅆ", "O": "ㅒ", "P": "ㅖ"}

KEY_TO_JAMO = {**_LOWER, **_SHIFT, **{k.upper(): v for k, v in _LOWER.items() if k.upper() not in _SHIFT}}
JAMO_TO_KEY = {}
for _k, _v in KEY_TO_JAMO.items():
    # 같은 자모가 소문자/대문자로 중복될 때는 소문자 키를 우선함
    if _v not in JAMO_TO_KEY or _k.islower():
        JAMO_TO_KEY[_v] = _k

CHO = "ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ"
JUNG = "ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ"
JONG = [""] + list("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ")

VOWELS = set(JUNG)
COMPOUND_VOWEL = {
    ("ㅗ", "ㅏ"): "ㅘ", ("ㅗ", "ㅐ"): "ㅙ", ("ㅗ", "ㅣ"): "ㅚ",
    ("ㅜ", "ㅓ"): "ㅝ", ("ㅜ", "ㅔ"): "ㅞ", ("ㅜ", "ㅣ"): "ㅟ",
    ("ㅡ", "ㅣ"): "ㅢ",
}
COMPOUND_FINAL = {
    ("ㄱ", "ㅅ"): "ㄳ", ("ㄴ", "ㅈ"): "ㄵ", ("ㄴ", "ㅎ"): "ㄶ",
    ("ㄹ", "ㄱ"): "ㄺ", ("ㄹ", "ㅁ"): "ㄻ", ("ㄹ", "ㅂ"): "ㄼ",
    ("ㄹ", "ㅅ"): "ㄽ", ("ㄹ", "ㅌ"): "ㄾ", ("ㄹ", "ㅍ"): "ㄿ",
    ("ㄹ", "ㅎ"): "ㅀ", ("ㅂ", "ㅅ"): "ㅄ",
}
SPLIT_VOWEL = {v: k for k, v in COMPOUND_VOWEL.items()}
SPLIT_FINAL = {v: k for k, v in COMPOUND_FINAL.items()}


def _syllable(cho: str, jung: str, jong: str) -> str:
    return chr(0xAC00 + (CHO.index(cho) * 21 + JUNG.index(jung)) * 28 + JONG.index(jong))


def compose(jamos: str) -> str:
    out: list[str] = []
    cho = jung = jong = None

    def flush():
        nonlocal cho, jung, jong
        if cho and jung:
            out.append(_syllable(cho, jung, jong or ""))
        elif cho:
            out.append(cho)
        elif jung:
            out.append(jung)
        cho = jung = jong = None

    for j in jamos:
        if j in VOWELS:
            if cho is None and jung is None:
                out.append(j)
            elif jung is None:
                jung = j
            elif jong is None:
                merged = COMPOUND_VOWEL.get((jung, j))
                if merged:
                    jung = merged
                else:
                    flush()
                    out.append(j)
            else:
                if jong in SPLIT_FINAL:
                    keep, move = SPLIT_FINAL[jong]
                else:
                    keep, move = "", jong
                jong = keep or None
                flush()
                cho, jung = move, j
        elif j in CHO or j in JONG:
            if cho is None and jung is None:
                cho = j
            elif jung is None:
                flush()
                cho = j
            elif jong is None:
                if j in JONG:
                    jong = j
                else:
                    flush()
                    cho = j
            else:
                merged = COMPOUND_FINAL.get((jong, j))
                if merged:
                    jong = merged
                else:
                    flush()
                    cho = j
        else:
            flush()
            out.append(j)
    flush()
    return "".join(out)


def unstick_shift(keys: str) -> str:
    """Shift를 못 뗀 채 이어 친 글자를 소문자로 되돌림.

    두벌식에서 Shift가 다른 자모를 내는 키는 QWERTOP뿐이라, 쌍자음을 치고 Shift가 눌린 채 이어 치면 나머지 글자가
    대문자로 나옴 (`내꺼`=soRj가 soRJ로). 나머지 키는 Shift를 눌러도 같은 자모라서 한글로 읽는 결과는 그대로임.
    QWERTOP 대문자에서 시작해 이어진 대문자만 되돌림. `JSON`, `GitHub`처럼 다른 대문자로 시작하면 그대로 둠.
    소문자가 하나도 없는 토큰(TLS, TODO)은 Shift가 걸린 게 아니라 약어나 CapsLock이므로 되돌리지 않음.
    `README`처럼 QWERTOP로 시작하는 섞인 약어는 되돌려지므로, 부르는 쪽이 원래 키의 판정도 함께 봐야 함."""
    if not any("a" <= ch <= "z" for ch in keys):
        return keys
    out: list[str] = []
    held = False
    for ch in keys:
        if ch in _SHIFT:
            held = True
        elif held and "A" <= ch <= "Z":
            ch = ch.lower()
        else:
            held = False
        out.append(ch)
    return "".join(out)


def en_to_ko(text: str) -> str:
    """영문 키 입력을 두벌식 한글로 조합함. 매핑에 없는 문자는 그대로 둠."""
    out: list[str] = []
    buf: list[str] = []
    for ch in text:
        if ch in KEY_TO_JAMO:
            buf.append(KEY_TO_JAMO[ch])
        else:
            if buf:
                out.append(compose("".join(buf)))
                buf = []
            out.append(ch)
    if buf:
        out.append(compose("".join(buf)))
    return "".join(out)


def _decompose(ch: str) -> list[str]:
    code = ord(ch) - 0xAC00
    if not 0 <= code < 11172:
        return [ch]
    cho, rest = divmod(code, 21 * 28)
    jung, jong = divmod(rest, 28)
    jamos = [CHO[cho]]
    jamos += list(SPLIT_VOWEL.get(JUNG[jung], JUNG[jung]))
    if jong:
        f = JONG[jong]
        jamos += list(SPLIT_FINAL.get(f, f))
    return jamos


def ko_to_en(text: str) -> str:
    """한글을 두벌식 영문 키 입력으로 되돌림."""
    out: list[str] = []
    for ch in text:
        for j in (_decompose(ch) if "가" <= ch <= "힣" else [ch]):
            if j in SPLIT_VOWEL:
                j_parts = SPLIT_VOWEL[j]
            elif j in SPLIT_FINAL:
                j_parts = SPLIT_FINAL[j]
            else:
                j_parts = (j,)
            out.extend(JAMO_TO_KEY.get(p, p) for p in j_parts)
    return "".join(out)
