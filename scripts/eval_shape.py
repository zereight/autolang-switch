#!/usr/bin/env python3
"""한글 모드 영어 모양 규칙(autolang/lexicon.py의 english_shape)을 켜고 끈 판정을 시드 여러 개로 비교함.

    python3 scripts/eval_shape.py

트리는 시드마다 train.fit_detector로 새로 학습하고, 채팅 목록은 학습에 쓴 한국어 어절(언어 모델 60% + 트리 20%)로만 만듦.
그래서 평가 분할의 채팅 자모와 NSMC 희귀 어절은 트리도 채팅 목록도 보지 못한 것임.

지표 (모두 학습에 쓰지 않은 입력):
  영어 단어/개발 용어 전환   평가 분할의 영어 단어와 개발 용어 목록 단어를 한글 모드로 쳤을 때 영어로 바꾸는 비율
  한국어 유지, 오타 유지     평가 분할 한국어 단어와, 키 하나를 자판 이웃 키나 아무 글자로 바꾼 오타를 한글 모드에서 유지하는 비율
  채팅 자모, 희귀 어절 유지   평가 분할의 자모만 어절, NSMC 희귀 어절(자모만, 음절+자모)을 한글 모드에서 유지하는 비율
  임의 문자열 유지          한글 모드로 친 임의 문자열을 유지하는 비율 (우리가 정한 기준)
  NSMC 원문               리뷰 원문 어절 전체를 한글 모드로 쳤을 때 규칙이 영어로 바꾸는 비율 (배포 모델 기준, 시드와 무관)
"""
from __future__ import annotations

import argparse
import random
import re
import sys
from collections import Counter
from pathlib import Path
from statistics import mean

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402

from autolang.detector import Detector  # noqa: E402
from autolang.engine import ko_to_en  # noqa: E402
from autolang.lexicon import Lexicon  # noqa: E402

JAMO = re.compile(r"[ㄱ-ㅣ]")
ROWS = ("qwertyuiop", "asdfghjkl", "zxcvbnm")


def neighbors() -> dict[str, str]:
    """자판에서 맞닿은 키 (같은 줄 좌우, 위아래 줄의 가까운 둘)."""
    pos = {ch: (r, c) for r, row in enumerate(ROWS) for c, ch in enumerate(row)}
    out = {}
    for ch, (r, c) in pos.items():
        near = {o for o, (r2, c2) in pos.items() if o != ch and abs(r2 - r) <= 1 and -1 <= (c2 + 0.5 * r2) - (c + 0.5 * r) <= 1}
        out[ch] = "".join(sorted(near))
    return out


NEAR = neighbors()


def typo(keys: str, rng: random.Random, near: bool) -> str:
    i = rng.choice([j for j, ch in enumerate(keys) if ch.lower() in NEAR])
    ch = keys[i]
    pool = NEAR[ch.lower()] if near else "abcdefghijklmnopqrstuvwxyz".replace(ch.lower(), "")
    new = rng.choice(pool)
    return keys[:i] + (new.upper() if ch.isupper() else new) + keys[i + 1:]


def is_jamo_only(w: str) -> bool:
    return all(JAMO.match(c) for c in w)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=3)
    args = ap.parse_args()

    ko = train.load_ko_words(ROOT / "data/ko/ko_50k.txt", [ROOT / "data/ko/nsmc_words.txt"])
    en = train.load_en_words(ROOT / "data/en/en_50k.txt", [ROOT / "data/en/dev_words.txt"], ko)
    base_en = set(train.load_words(ROOT / "data/en/en_50k.txt", train.EN_WORD))
    rare = train.load_words(ROOT / "data/ko/nsmc_rare.txt", train.KO_TOKEN)
    ko_lm, ko_tr, ko_te = train.split(ko)
    chat = frozenset(w for w in ko_lm + ko_tr if is_jamo_only(w))
    lex = Lexicon(frozenset(), chat)
    trng = random.Random(7)
    ko_keys = [ko_to_en(w) for w in ko_te]
    near_typos = [typo(k, trng, True) for k in ko_keys if len(k) >= 3][:5000]
    any_typos = [typo(k, trng, False) for k in ko_keys if len(k) >= 3][:5000]
    groups = {
        "chat jamo (test split)": [ko_to_en(w) for w in ko_te if is_jamo_only(w)],
        "NSMC rare, jamo only": [ko_to_en(w) for w in rare if is_jamo_only(w)],
        "NSMC rare, syllables + jamo": [ko_to_en(w) for w in rare if JAMO.search(w) and not is_jamo_only(w)],
    }

    rows: dict[str, list[tuple[float, float]]] = {}

    def add(name: str, off: float, on: float) -> None:
        rows.setdefault(name, []).append((off, on))

    for seed in range(args.seeds):
        det, test_words, test_noise, _ = train.fit_detector(ko, en, seed=seed)

        def switch(keys: str, rule: bool) -> bool:
            return det.predict(keys, "ko").switch or (rule and lex.english_shape(keys, "ko", det))

        def rate(keys: list[str], want_switch: bool) -> tuple[float, float]:
            return tuple(mean(switch(k, r) == want_switch for k in keys) for r in (False, True))

        en_words = [k for k, y in test_words if not y and k.lower() in base_en]
        dev_words = [k for k, y in test_words if not y and k.lower() not in base_en]
        add("English words -> english", *rate(en_words, True))
        add("dev word list -> english", *rate(dev_words, True))
        add("DEV_EVAL -> english", *rate(list(train.DEV_EVAL), True))
        add("Korean words keep", *rate(ko_keys, False))
        add("Korean neighbor-key typos keep", *rate(near_typos, False))
        add("Korean any-key typos keep", *rate(any_typos, False))
        for name, keys in groups.items():
            add(name + " keep", *rate(keys, False))
        add("noise keep (our policy)", *rate(test_noise, False))
        print(f"seed {seed} done", flush=True)

    print(f"\n| ko mode, mean of {args.seeds} seeds | rule off | rule on |\n|---|---|---|")
    for name, vals in rows.items():
        print(f"| {name} | {mean(v[0] for v in vals):.3f} | {mean(v[1] for v in vals):.3f} |")

    # 배포 모델로 NSMC 리뷰 원문 전체를 한글 모드로 쳤을 때
    det = Detector.load(ROOT / "models/detector.json")
    tokens: Counter[str] = Counter()
    for line in (ROOT / "data/nsmc/ratings.txt").read_text(encoding="utf-8").splitlines()[1:]:
        parts = line.split("\t")
        if len(parts) >= 2:
            tokens.update(re.findall(r"[가-힣ㄱ-ㅣ]+", parts[1]))
    total = sum(tokens.values())
    fired = Counter({t: c for t, c in tokens.items() if det.lexicon.english_shape(ko_to_en(t), "ko", det)})
    tree = sum(c for t, c in tokens.items() if det.predict(ko_to_en(t), "ko").switch)
    print(f"\nNSMC raw reviews ({total} tokens): rule switches {sum(fired.values()) / total:.5%}, tree alone {tree / total:.5%}")
    print("  " + " ".join(f"{t}({c})" for t, c in fired.most_common(20)))


if __name__ == "__main__":
    main()
