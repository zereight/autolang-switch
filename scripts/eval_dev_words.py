#!/usr/bin/env python3
"""개발 용어 목록(data/en/dev_words.txt)을 영어 학습 데이터에 넣었을 때의 효과를 시드 여러 개로 비교함.

    python3 scripts/eval_dev_words.py

지표 (모두 학습에 쓰지 않은 데이터):
- 기본 목록 평가 세트: 모드별 유지율/전환율 (train.evaluate와 같음)
- 개발 용어: DEV_EVAL을 한글 모드에서 영어로 바꾼 비율, 영문 모드에서 유지한 비율
- 채팅 자모: 자주 쓰는 자모만 어절을 k조각 교차 검증해 한글 모드에서 유지한 비율
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path
from statistics import mean

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import eval_jamo  # noqa: E402
import train  # noqa: E402

# 이름 -> ((최소 빈도, 최소 길이) 또는 None, 트리 깊이)
CONFIGS = {
    "no dev words, depth 6": (None, 6),
    "dev min4 len3, depth 6": ((4, 3), 6),
    "dev min4 len3, depth 7": ((4, 3), 7),
    "dev min4 len3, depth 8": ((4, 3), 8),
}


def metrics(ko: list[str], en: list[str], base_en: set[str], seed: int, folds: int, depth: int) -> dict[str, float]:
    det, test_words, _, _ = train.fit_detector(ko, en, seed=seed, depth=depth)
    base = [(k, y) for k, y in test_words if y or k.lower() in base_en]
    ko_keys = [k for k, y in base if y]
    en_keys = [k for k, y in base if not y]
    out = {
        "ko:keepKO": mean(not det.predict(k, "ko").switch for k in ko_keys),
        "ko:switchEN": mean(det.predict(k, "ko").switch for k in en_keys),
        "en:keepEN": mean(not det.predict(k, "en").switch for k in en_keys),
        "en:switchKO": mean(det.predict(k, "en").switch for k in ko_keys),
        "dev:ko->en": mean(det.predict(w, "ko").switch for w in train.DEV_EVAL),
        "dev:en keep": mean(not det.predict(w, "en").switch for w in train.DEV_EVAL),
    }
    chat = [w for w in ko if eval_jamo.jamo_only(w)]
    out["chat keep"] = mean(not det.predict(train.ko_to_en(w), "ko").switch for w in chat)
    kept = 0
    for f in range(folds):
        held = {w for w in chat if eval_jamo.fold_of(w, folds) == f}
        d = train.fit_detector([w for w in ko if w not in held], en, seed=seed, depth=depth)[0]
        kept += sum(not d.predict(train.ko_to_en(w), "ko").switch for w in held)
    out["chat CV keep"] = kept / len(chat)
    return out


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seeds", type=int, default=3)
    ap.add_argument("--folds", type=int, default=5)
    args = ap.parse_args()
    ko = train.load_ko_words(ROOT / "data/ko/ko_50k.txt", [ROOT / "data/ko/nsmc_words.txt"])
    base_path = ROOT / "data/en/en_50k.txt"
    base_en = set(train.load_words(base_path, train.EN_WORD))
    rows = []
    for name, (cfg, depth) in CONFIGS.items():
        extra = [] if cfg is None else [ROOT / "data/en/dev_words.txt"]
        min_count, min_len = cfg or (0, 0)
        en = train.load_en_words(base_path, extra, ko, min_count, min_len)
        runs = [metrics(ko, en, base_en, s, args.folds, depth) for s in range(args.seeds)]
        avg = {k: mean(r[k] for r in runs) for k in runs[0]}
        rows.append((name, len(en) - len(base_en), avg))
        print(f"{name}: extra={len(en) - len(base_en)} " + " ".join(f"{k}={v:.4f}" for k, v in avg.items()), flush=True)
    keys = list(rows[0][2])
    print("\n| config | extra | " + " | ".join(keys) + " |")
    print("|---|---|" + "---|" * len(keys))
    for name, n, avg in rows:
        print(f"| {name} | {n} | " + " | ".join(f"{avg[k]:.4f}" for k in keys) + " |")


if __name__ == "__main__":
    main()
