#!/usr/bin/env python3
"""여러 모델을 같은 고정 평가 세트에서 비교함.

    python3 scripts/compare_models.py models/a.json models/b.json

평가 세트 (모두 해시 분할의 평가 몫이라 어느 모델도 학습에 쓰지 않음):
  base      FrequencyWords 한국어/영어 단어와 임의 문자열
  nsmc-*    NSMC 어절 중 FrequencyWords 한국어 목록에 없는 것. 자모만 / 자모 섞임 / 음절만으로 나눔
"""
from __future__ import annotations

import random
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402

from autolang.detector import Detector  # noqa: E402
from autolang.engine import ko_to_en  # noqa: E402

JAMO = re.compile(r"[ㄱ-ㅣ]")


def rates(det: Detector, keys: list[str], label: int) -> str:
    right, wrong = ("ko", "en") if label else ("en", "ko")
    keep = sum(not det.predict(k, right).switch for k in keys) / len(keys)
    switch = sum(det.predict(k, wrong).switch for k in keys) / len(keys)
    return f"keep in {right} {keep:.4f}  switch from {wrong} {switch:.4f}"


def main() -> None:
    paths = sys.argv[1:]
    ko = train.load_words(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en = train.load_words(train.ROOT / "data/en/en_50k.txt", train.EN_WORD)
    nsmc = train.load_words(train.ROOT / "data/ko/nsmc_words.txt", train.KO_TOKEN)
    _, _, ko_test = train.split(ko)
    _, _, en_test = train.split(en)
    ko_set = set(ko)
    _, _, nsmc_test = train.split([w for w in nsmc if w not in ko_set])
    rng = random.Random(7)
    noise = train.noise_strings(2000, set(en), ko_set | set(nsmc), rng)
    sets = {
        "base KO": ([ko_to_en(w) for w in ko_test], 1),
        "base EN": (en_test, 0),
        "nsmc jamo-only": ([ko_to_en(w) for w in nsmc_test if all(JAMO.match(c) for c in w)], 1),
        "nsmc mixed": ([ko_to_en(w) for w in nsmc_test if JAMO.search(w) and not all(JAMO.match(c) for c in w)], 1),
        "nsmc syllables": ([ko_to_en(w) for w in nsmc_test if not JAMO.search(w)], 1),
    }
    for path in paths:
        det = Detector.load(path)
        print(f"== {path}")
        for name, (keys, label) in sets.items():
            print(f"  {name:<15} n={len(keys):<5} {rates(det, keys, label)}")
        for mode in ("en", "ko"):
            keep = sum(not det.predict(k, mode).switch for k in noise) / len(noise)
            print(f"  noise in {mode}     n={len(noise):<5} keep {keep:.4f}")
        train.evaluate_cases(det)


if __name__ == "__main__":
    main()
