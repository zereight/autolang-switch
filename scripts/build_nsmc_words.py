#!/usr/bin/env python3
"""NSMC 리뷰를 공백으로 나눠, 한글 음절과 자모로만 된 어절의 빈도 목록을 만듦.

    python3 scripts/build_nsmc_words.py   # data/nsmc/ratings.txt -> data/ko/nsmc_words.txt, nsmc_rare.txt

출력 형식은 FrequencyWords와 같은 "어절 빈도"임. --min-count 미만으로 나온 어절은 학습에 쓰지 않고
nsmc_rare.txt에 따로 저장해 평가에 씀. 두벌식으로 친 키를 다시 조합했을 때
같은 글자가 나오지 않는 어절(예: 'ㄱㅏ'는 '가'로 조합됨)은 실제로 입력될 수 없으므로 뺌.
"""
from __future__ import annotations

import argparse
import re
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from autolang.engine import en_to_ko, ko_to_en  # noqa: E402

TOKEN = re.compile(r"[가-힣ㄱ-ㅣ]+")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", type=Path, default=ROOT / "data/nsmc/ratings.txt")
    ap.add_argument("--out", type=Path, default=ROOT / "data/ko/nsmc_words.txt")
    ap.add_argument("--rare-out", type=Path, default=ROOT / "data/ko/nsmc_rare.txt")
    ap.add_argument("--min-count", type=int, default=3)
    args = ap.parse_args()

    counts: Counter[str] = Counter()
    lines = args.src.read_text(encoding="utf-8").splitlines()[1:]  # 첫 줄은 머리글
    for line in lines:
        parts = line.split("\t")
        if len(parts) != 3:
            continue
        for tok in parts[1].split():
            tok = tok.strip(".,!?~^;:\"'()[]")
            if TOKEN.fullmatch(tok):
                counts[tok] += 1
    typable = [(t, c) for t, c in counts.most_common() if en_to_ko(ko_to_en(t)) == t]
    kept = [(t, c) for t, c in typable if c >= args.min_count]
    rare = [(t, c) for t, c in typable if c < args.min_count]
    args.out.write_text("".join(f"{t} {c}\n" for t, c in kept), encoding="utf-8")
    args.rare_out.write_text("".join(f"{t} {c}\n" for t, c in rare), encoding="utf-8")
    jamo = [(t, c) for t, c in kept if re.fullmatch(r"[ㄱ-ㅣ]+", t)]
    print(f"reviews={len(lines)} tokens={len(counts)} kept={len(kept)} (jamo-only {len(jamo)}) rare={len(rare)}")
    print("top jamo-only:", " ".join(f"{t}:{c}" for t, c in jamo[:30]))


if __name__ == "__main__":
    main()
