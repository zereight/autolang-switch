"""키 입력 문자열에서 결정 트리용 수치 특징을 뽑음."""
from __future__ import annotations

from dataclasses import dataclass

from .engine import en_to_ko
from .lm import CharNgram

FEATURE_NAMES: tuple[str, ...] = (
    "mode_ko",
    "length",
    "en_lp",
    "ko_lp",
    "lp_diff",
    "jamo_ratio",
    "syl_lp",
    "upper_nonshift",
    "consonant_only",
)

# 치는 중인 단어의 앞부분을 판정하는 트리(autolang/prefix.py)의 특징
PREFIX_FEATURE_NAMES: tuple[str, ...] = (
    "mode_ko",
    "length",
    "en_lp_open",
    "ko_lp_open",
    "lp_diff_open",
    "syl_lp_open",
    "inner_loose_ratio",
    "inner_loose_vowels",
    "english_prefix",
    "upper_nonshift",
)

# 두벌식에서 Shift가 다른 자모를 내는 키
_KO_SHIFT = frozenset("QWERTOP")


@dataclass(frozen=True)
class LanguageModels:
    en_keys: CharNgram  # 영어 단어의 키 문자열
    ko_keys: CharNgram  # 한국어 단어를 영타로 바꾼 키 문자열
    ko_syllables: CharNgram  # 한국어 음절 열

    def to_dict(self) -> dict:
        return {
            "en_keys": self.en_keys.to_dict(),
            "ko_keys": self.ko_keys.to_dict(),
            "ko_syllables": self.ko_syllables.to_dict(),
        }

    @classmethod
    def from_dict(cls, d: dict) -> LanguageModels:
        return cls(
            en_keys=CharNgram.from_dict(d["en_keys"]),
            ko_keys=CharNgram.from_dict(d["ko_keys"]),
            ko_syllables=CharNgram.from_dict(d["ko_syllables"]),
        )


def is_loose_jamo(ch: str) -> bool:
    return "\u3131" <= ch <= "\u3163"


def is_loose_consonant(ch: str) -> bool:
    return "\u3131" <= ch <= "\u314e"


def extract(keys: str, lms: LanguageModels, mode: str) -> list[float]:
    """mode: 키를 칠 때의 입력 모드 ("en" 또는 "ko")."""
    ko = en_to_ko(keys)
    en_lp = lms.en_keys.avg_logprob(keys.lower())
    ko_lp = lms.ko_keys.avg_logprob(keys)
    loose = sum(1 for c in ko if is_loose_jamo(c))
    return [
        float(mode == "ko"),
        float(len(keys)),
        en_lp,
        ko_lp,
        ko_lp - en_lp,
        loose / max(len(ko), 1),
        lms.ko_syllables.avg_logprob(ko),
        float(sum(1 for c in keys if c.isupper() and c not in _KO_SHIFT)),
        float(bool(ko) and all(is_loose_consonant(c) for c in ko)),
    ]


def extract_prefix(keys: str, lms: LanguageModels, mode: str, english_prefix: bool) -> list[float]:
    """치는 중인 단어의 앞부분 특징. 언어 모델 점수는 끝 기호 없이 계산함: 앞부분은 단어가 끝난 것이 아니므로
    `믿ㅇ`(aled)처럼 음절 중간에서 멈춘 한국어가 끝 기호 때문에 낯설게 보이지 않게 함.
    마지막 글자는 치는 중이라 낱자모가 자연스러우므로 그 앞 글자들(inner)의 낱자모만 셈.
    english_prefix: 영어 사전에 이 키로 시작하는 단어가 있는지 (Lexicon.english_prefix)."""
    ko = en_to_ko(keys)
    en_lp = lms.en_keys.avg_logprob(keys.lower(), end=False)
    ko_lp = lms.ko_keys.avg_logprob(keys, end=False)
    inner = ko[:-1]
    loose = sum(1 for c in inner if is_loose_jamo(c))
    vowels = sum(1 for c in inner if is_loose_jamo(c) and not is_loose_consonant(c))
    return [
        float(mode == "ko"),
        float(len(keys)),
        en_lp,
        ko_lp,
        ko_lp - en_lp,
        lms.ko_syllables.avg_logprob(ko, end=False),
        loose / max(len(inner), 1),
        float(vowels),
        float(english_prefix),
        float(sum(1 for c in keys if c.isupper() and c not in _KO_SHIFT)),
    ]
