#!/usr/bin/env python3
"""실제 타이핑 벤치마크(mac/Sources/autolang-bench)에 쓸 사례를 만듦.

    python3 scripts/bench_cases.py --per-group 40   # models/bench_cases.json

사례마다 (입력 모드, 키, 기대 결과)임. 기대 결과는 사용자가 의도한 글자임.
평가 세트 단어만 써서 우리 모델의 학습 데이터와 겹치지 않음.
다른 제품은 같은 공개 단어 목록 전체로 만들어졌을 수 있으므로, 그 제품에는 학습 데이터일 수 있음.
"""
from __future__ import annotations

import argparse
import json
import random
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402

from autolang.engine import en_to_ko, ko_to_en  # noqa: E402

JAMO = re.compile(r"[ㄱ-ㅣ]")
DEV = train.DEV_EVAL


PER_GROUP = 40
SEED = 11


def build_cases(n: int = PER_GROUP, seed: int = SEED) -> list[dict]:
    """벤치마크 사례를 만듦. scripts/diag_cases.py가 같은 사례를 빼려고 기본값으로 다시 부름."""
    rng = random.Random(seed)

    ko = train.load_words(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en = train.load_words(train.ROOT / "data/en/en_50k.txt", train.EN_WORD)
    nsmc = train.load_words(train.ROOT / "data/ko/nsmc_words.txt", train.KO_TOKEN)
    rare = train.load_words(train.ROOT / "data/ko/nsmc_rare.txt", train.KO_TOKEN)
    _, _, ko_test = train.split(ko)
    _, _, en_test = train.split(en)
    _, _, nsmc_test = train.split([w for w in nsmc if w not in set(ko)])
    # 키 입력으로 바로 칠 수 있고 너무 짧거나 긴 단어만 씀
    ko_pool = [w for w in ko_test + nsmc_test if 2 <= len(w) <= 6 and not JAMO.search(w)]
    en_pool = [w for w in en_test if 3 <= len(w) <= 10]
    chat = sorted({w for w in nsmc + rare if 2 <= len(w) <= 5 and all(JAMO.match(c) for c in w)})

    cases = []

    def add(group: str, mode: str, keys: str, expected: str) -> None:
        cases.append({"id": len(cases), "group": group, "mode": mode, "keys": keys, "expected": expected})

    for w in rng.sample(ko_pool, n):
        add("ko word, en mode -> hangul", "en", ko_to_en(w), w)
    for w in rng.sample(ko_pool, n):
        add("ko word, ko mode -> keep", "ko", ko_to_en(w), w)
    for w in rng.sample(en_pool, n):
        add("en word, en mode -> keep", "en", w, w)
    for w in rng.sample(en_pool, n):
        add("en word, ko mode -> english", "ko", w, w)
    for w in rng.sample(DEV, min(n, len(DEV))):
        add("dev term, en mode -> keep", "en", w, w)
    for w in rng.sample(DEV, min(n, len(DEV))):
        add("dev term, ko mode -> english", "ko", w, w)
    for w in rng.sample(chat, min(n, len(chat))):
        add("chat jamo, ko mode -> keep", "ko", ko_to_en(w), w)
    for w in rng.sample(chat, min(n, len(chat))):
        add("chat keys, en mode -> keep", "en", ko_to_en(w), ko_to_en(w))
    for s in train.noise_strings(n, set(en), set(ko) | set(nsmc), rng):
        add("noise, en mode -> keep", "en", s, s)
    for s in train.noise_strings(n, set(en), set(ko) | set(nsmc), rng):
        add("noise, ko mode -> keep", "ko", s, en_to_ko(s))

    rng.shuffle(cases)
    return cases


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--per-group", type=int, default=PER_GROUP)
    ap.add_argument("--seed", type=int, default=SEED)
    ap.add_argument("--out", type=Path, default=ROOT / "models/bench_cases.json")
    args = ap.parse_args()
    cases = build_cases(args.per_group, args.seed)
    args.out.write_text(json.dumps(cases, ensure_ascii=False, indent=0), encoding="utf-8")
    print(f"wrote {len(cases)} cases to {args.out}")


if __name__ == "__main__":
    main()
