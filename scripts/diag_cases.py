#!/usr/bin/env python3
"""다른 제품(Catchtype 등)과 비교해 우리 모델의 약점을 찾는 진단용 벤치마크 사례를 만듦.

    python3 scripts/diag_cases.py                  # models/diag_cases.json
    cd mac && .build/release/autolang-bench --cases ../models/diag_cases.json --out ../models/bench/diag-catchtype.json --target Catchtype
    cd mac && .build/release/autolang-bench --cases ../models/diag_cases.json --out ../models/bench/diag-autolang.json --target Autolang
    python3 scripts/diag_report.py models/bench/diag-catchtype.json models/bench/diag-autolang.json

목적은 다른 제품이 맞히고 우리가 틀린 사례를 모아 새 특징을 찾는 것임. 다른 제품의 출력을 학습 라벨로 쓰지 않음.
그래서 기대 결과(정답)를 이미 아는 입력만 씀. 뜻 없는 임의 문자열처럼 정답이 우리가 정한 기준뿐인 입력은 넣지 않음.

평가에 쓰는 단어와 겹치지 않게 다음을 모두 뺌:
  - 단어 목록의 평가 분할 (train.split의 마지막 20%)
  - train.DEV_EVAL, train.CASES의 키
  - 기존 벤치마크 사례 (scripts/bench_cases.py 기본값 400건)
  - NSMC 희귀 어절 (data/ko/nsmc_rare.txt, scripts/eval_jamo.py의 보류 데이터)

그룹:
  dev rare      개발 용어 목록에서 빈도가 학습 기준(--extra-en-min-count 4) 미만이라 학습과 사전에 없는 단어. 처음 보는 개발 용어
  identifier    Python 표준 라이브러리 소스의 식별자 중 영어 목록에 없는 것. 처음 보는 코드 용어
  en word       영어 목록의 학습 분할 단어. 한글 모드에서 영어로 바꾸는지 봄
  ko word, chat 한국어 학습 분할 단어와 NSMC 자모 어절. 위 그룹을 고치다 한국어를 망치지 않는지 보는 대조군
한글 모드로 친 영어 사례는 한글로 읽었을 때 낱자모만 남으면 그룹 이름에 "(jamo only)"를 붙임 (npm=ㅜㅔㅡ 같은 꼴).
이 꼴은 지금 특징으로 채팅 자모와 구별되지 않는다고 README에 적은 부분임.
"""
from __future__ import annotations

import argparse
import json
import random
import re
import sys
import sysconfig
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import bench_cases  # noqa: E402
import train  # noqa: E402

from autolang.engine import en_to_ko, ko_to_en  # noqa: E402

JAMO = re.compile(r"[ㄱ-ㅣ]")
IDENT = re.compile(r"\b[A-Za-z]{3,14}\b")
TRAIN_MIN_COUNT = 4  # scripts/train.py --extra-en-min-count 기본값


def is_train_split(word: str) -> bool:
    return train.bucket(word) < 8


def jamo_only(keys: str) -> bool:
    return all(JAMO.match(c) for c in en_to_ko(keys))


def identifiers(src: Path, min_count: int) -> dict[str, int]:
    counts: dict[str, int] = {}
    for path in sorted(src.rglob("*.py")):
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for tok in IDENT.findall(text):
            counts[tok] = counts.get(tok, 0) + 1
    return {t: c for t, c in counts.items() if c >= min_count}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dev-ko", type=int, default=200, help="dev rare, 한글 모드 -> 영어")
    ap.add_argument("--ident-ko", type=int, default=150, help="identifier, 한글 모드 -> 영어")
    ap.add_argument("--en-ko", type=int, default=100, help="en word, 한글 모드 -> 영어")
    ap.add_argument("--control", type=int, default=50, help="대조군 그룹마다")
    ap.add_argument("--identifiers-from", type=Path, default=Path(sysconfig.get_paths()["stdlib"]))
    ap.add_argument("--ident-min-count", type=int, default=5)
    ap.add_argument("--seed", type=int, default=23)
    ap.add_argument("--out", type=Path, default=ROOT / "models/diag_cases.json")
    args = ap.parse_args()
    rng = random.Random(args.seed)

    ko = train.load_words(ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en = train.load_words(ROOT / "data/en/en_50k.txt", train.EN_WORD)
    nsmc = train.load_words(ROOT / "data/ko/nsmc_words.txt", train.KO_TOKEN)
    rare = set(train.load_words(ROOT / "data/ko/nsmc_rare.txt", train.KO_TOKEN))
    dev = train.load_counts_file(ROOT / "data/en/dev_words.txt", train.EN_WORD)
    ko_vocab = set(ko) | set(nsmc)
    en_lower = {w.lower() for w in en}

    # 평가에 쓰는 키(소문자)와 한글 어절
    held_keys = {w.lower() for w in train.DEV_EVAL}
    held_keys |= {k.lower() for _, _, keys in train.CASES.values() for k in keys}
    held_text: set[str] = set()
    for c in bench_cases.build_cases():
        held_keys.add(c["keys"].lower())
        held_text.add(c["expected"])
    used: set[str] = set()

    def fresh(keys: str, text: str) -> bool:
        low = keys.lower()
        if low in held_keys or low in used or text in held_text or text in rare:
            return False
        used.add(low)
        return True

    def english_ok(w: str) -> bool:
        # 한글 모드로 치면 한국어 단어가 되는 것(go -> 해)은 정답이 둘이라 뺌
        return en_to_ko(w) not in ko_vocab and en_to_ko(w.lower()) not in ko_vocab

    dev_rare = sorted(w for w, n in dev.items()
                      if n < TRAIN_MIN_COUNT and len(w) >= 3 and w not in en_lower and english_ok(w))
    idents = sorted(t for t in identifiers(args.identifiers_from, args.ident_min_count)
                    if t.lower() not in en_lower and t.lower() not in dev and english_ok(t))
    en_train = [w for w in en if 3 <= len(w) <= 10 and is_train_split(w) and english_ok(w)]
    ko_train = [w for w in ko if 2 <= len(w) <= 6 and not JAMO.search(w) and is_train_split(w)]
    chat = sorted({w for w in nsmc if 2 <= len(w) <= 5 and all(JAMO.match(c) for c in w) and is_train_split(w)})

    cases: list[dict] = []

    def add(group: str, mode: str, keys: str, expected: str) -> None:
        if mode == "ko" and expected == keys and jamo_only(keys):
            group += " (jamo only)"
        cases.append({"id": len(cases), "group": group, "mode": mode, "keys": keys, "expected": expected})

    def pick(pool: list[str], n: int, to_keys) -> list[str]:
        """pool을 섞어 앞에서부터 평가 데이터와 겹치지 않는 것을 n개 고름."""
        out: list[str] = []
        for w in rng.sample(pool, len(pool)):
            if len(out) >= n:
                break
            if fresh(to_keys(w), w):
                out.append(w)
        return out

    def english_group(name: str, pool: list[str], n_ko: int, n_en: int) -> None:
        picked = pick(pool, n_ko + n_en, str)
        for w in picked[:n_ko]:
            add(f"{name}, ko mode -> english", "ko", w, w)
        for w in picked[n_ko:]:
            add(f"{name}, en mode -> keep", "en", w, w)

    english_group("dev rare", dev_rare, args.dev_ko, args.control)
    english_group("identifier", idents, args.ident_ko, args.control)
    english_group("en word", en_train, args.en_ko, 0)

    ko_picked = pick(ko_train, 2 * args.control, ko_to_en)
    for w in ko_picked[: args.control]:
        add("ko word, ko mode -> keep", "ko", ko_to_en(w), w)
    for w in ko_picked[args.control:]:
        add("ko word, en mode -> hangul", "en", ko_to_en(w), w)
    for w in pick(chat, args.control, ko_to_en):
        add("chat jamo, ko mode -> keep", "ko", ko_to_en(w), w)

    rng.shuffle(cases)
    for i, c in enumerate(cases):
        c["id"] = i
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(cases, ensure_ascii=False, indent=0), encoding="utf-8")
    counts: dict[str, int] = {}
    for c in cases:
        counts[c["group"]] = counts.get(c["group"], 0) + 1
    print(f"pools: dev rare={len(dev_rare)} identifier={len(idents)} (from {args.identifiers_from})"
          f" en word={len(en_train)} ko word={len(ko_train)} chat={len(chat)}")
    for g in sorted(counts):
        print(f"  {counts[g]:4d}  {g}")
    print(f"wrote {len(cases)} cases to {args.out}")


if __name__ == "__main__":
    main()
