#!/usr/bin/env python3
"""자모가 들어간 구어체 어절에서 NSMC 추가 효과를 측정함.

    python3 scripts/eval_jamo.py

1. 희귀 어절: NSMC에서 --min-count 미만으로 나와 학습에 쓰지 않은 어절 (nsmc_rare.txt).
   자모만 / 음절+자모로 나눠 두 모델(NSMC 없음, NSMC 있음)을 비교함
2. 교차 검증: 학습에 쓰는 자모만 어절을 k조각으로 나눠, 한 조각씩 학습에서 빼고 그 조각으로 평가함

정답:
- 자모만 어절: 한글 모드에서도 영문 모드에서도 유지 (영문 모드의 zz는 zz로 둠)
- 음절+자모 어절 (재밌어요ㅋㅋ 등): 한글 모드에서 유지, 영문 모드에서 친 경우는 한글로 전환
"""
from __future__ import annotations

import argparse
import hashlib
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


def jamo_only(w: str) -> bool:
    return all(JAMO.match(c) for c in w)


def keep_rates(det: Detector, words: list[str]) -> tuple[float, float, list[str]]:
    """(한글 모드 유지율, 영문 모드 유지율, 한글 모드에서 바뀐 어절)."""
    keys = [ko_to_en(w) for w in words]
    ko_miss = [w for w, k in zip(words, keys) if det.predict(k, "ko").switch]
    en_keep = sum(not det.predict(k, "en").switch for k in keys) / len(keys)
    return 1 - len(ko_miss) / len(words), en_keep, ko_miss


def report(name: str, det: Detector, words: list[str], en_should_switch: bool = False) -> None:
    ko_keep, en_keep, miss = keep_rates(det, words)
    shown = " ".join(miss[:12]) + (" ..." if len(miss) > 12 else "")
    en_part = f"switch in en {1 - en_keep:.3f}" if en_should_switch else f"keep in en {en_keep:.3f}"
    print(f"  {name:<28} n={len(words):<5} keep in ko {ko_keep:.3f}  {en_part}  ko misses: {shown}")


def fold_of(word: str, k: int) -> int:
    return int(hashlib.sha1(word.encode("utf-8")).hexdigest(), 16) % k


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--folds", type=int, default=5)
    args = ap.parse_args()

    base_ko = train.load_words(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en = train.load_words(train.ROOT / "data/en/en_50k.txt", train.EN_WORD)
    nsmc = train.load_words(train.ROOT / "data/ko/nsmc_words.txt", train.KO_TOKEN)
    rare = train.load_words(train.ROOT / "data/ko/nsmc_rare.txt", train.KO_TOKEN)
    base_set = set(base_ko)
    with_nsmc = base_ko + [w for w in nsmc if w not in base_set]

    print("fitting models without / with NSMC ...", flush=True)
    det_base = train.fit_detector(base_ko, en)[0]
    det_nsmc = train.fit_detector(with_nsmc, en)[0]

    rare_jamo = [w for w in rare if jamo_only(w)]
    rare_mixed = [w for w in rare if JAMO.search(w) and not jamo_only(w)]
    print("1. rare NSMC words (not in any training data)")
    for name, det in (("without NSMC", det_base), ("with NSMC", det_nsmc)):
        report(f"{name}: jamo-only", det, rare_jamo)
        report(f"{name}: syllables+jamo", det, rare_mixed, en_should_switch=True)

    frequent_jamo = [w for w in nsmc if jamo_only(w)]
    print(f"2. {args.folds}-fold cross-validation on {len(frequent_jamo)} frequent jamo-only words")
    report("without NSMC (never trained)", det_base, frequent_jamo)
    ko_miss: list[str] = []
    en_keep_total = 0.0
    for f in range(args.folds):
        held = {w for w in frequent_jamo if fold_of(w, args.folds) == f}
        det = train.fit_detector([w for w in with_nsmc if w not in held], en)[0]
        ko_keep, en_keep, miss = keep_rates(det, sorted(held))
        ko_miss += miss
        en_keep_total += en_keep * len(held)
        print(f"    fold {f}: n={len(held)} keep in ko {ko_keep:.3f} keep in en {en_keep:.3f}", flush=True)
    n = len(frequent_jamo)
    print(
        f"  {'with NSMC (held out)':<28} n={n:<5} keep in ko {1 - len(ko_miss) / n:.3f}"
        f"  keep in en {en_keep_total / n:.3f}  ko misses: {' '.join(ko_miss)}"
    )


if __name__ == "__main__":
    main()
