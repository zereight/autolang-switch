#!/usr/bin/env python3
"""영어 단어 바로 뒤에 띄어쓰기 없이 붙은 한국어(`ci다돌면`, `PR올리고`)의 분리를 보류 데이터로 잼.

    python3 scripts/eval_free_tail.py

사전은 단어의 80%(언어 모델 + 트리 학습 몫)로만 만들고, 보류 20%의 한국어 단어를 꼬리로, 영어 사전 단어를 앞부분으로 이어 붙임.
- 재현율: 영어 단어 + 보류 한국어 단어를 영문 모드와 한글 모드로 쳤을 때 나뉘는 비율. 앞부분이 한글로 읽으면 온전한 음절인 단어(ci=챠)와
  낱자모가 남는 단어(pr=ㅔㄱ)를 나눠서 잼
- 오탐: 한국어 어절 전체(온전한 한글)가 영어 + 한국어로 잘못 갈리는 수와 토큰 가중 비율, 보류 영어 단어(사전에 없는)와
  영어 단어 두 개를 이어 붙인 복합어가 잘못 갈리는 수
조사/어미 꼬리로 나뉘는 기존 규칙(Lexicon.split)은 바뀌지 않으므로, 이 규칙은 기존에 나뉘지 않던 토큰만 바꿈.
"""
from __future__ import annotations

import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402

from autolang.detector import Detector  # noqa: E402
from autolang.engine import en_to_ko, ko_to_en  # noqa: E402
from autolang.lexicon import FREE_TAIL_MIN_KEYS, SHORT_STEMS, Lexicon, _is_syllables  # noqa: E402

MODES = ("en", "ko")


def main() -> None:
    det = Detector.load(ROOT / "models/detector.json")
    ko_all = train.load_ko_words(train.ROOT / "data/ko/ko_50k.txt", [train.ROOT / "data/ko/nsmc_words.txt"])
    en_all = train.load_en_words(train.ROOT / "data/en/en_50k.txt", [train.ROOT / "data/en/dev_words.txt"], ko_all, 4)
    ko_lm, ko_tr, ko_te = train.split(ko_all)
    en_lm, en_tr, en_te = train.split(en_all)
    ko_counts = train.load_counts_file(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en_counts = train.load_counts_file(train.ROOT / "data/en/en_50k.txt", train.EN_WORD)
    lex = Lexicon.build(en_lm + en_tr, ko_lm + ko_tr, ko_counts=ko_counts, en_counts=en_counts)
    det.lexicon = lex
    rng = random.Random(4)

    def hit(keys: str, mode: str):
        sp = lex.free_split(keys, mode, det)
        return sp

    ko_clean = [w for w in ko_all if _is_syllables(w)]
    ko_te_clean = [w for w in ko_te if _is_syllables(w) and len(ko_to_en(w)) >= FREE_TAIL_MIN_KEYS]
    total = sum(ko_counts.get(w, 0) for w in ko_counts)
    print(f"사전: free_stems={len(lex.free_stems)} (영어 {len(lex.english)}개 중), 꼬리 {FREE_TAIL_MIN_KEYS}키 이상")

    stems = sorted({w for w in en_lm + en_tr if 2 <= len(w) <= 8 and w.isalpha()} | set(SHORT_STEMS))
    groups = {"온전한 음절로 읽히는 앞부분(ci=챠)": [s for s in stems if _is_syllables(en_to_ko(s))],
              "낱자모가 남는 앞부분(pr=ㅔㄱ)": [s for s in stems if not _is_syllables(en_to_ko(s))]}
    print("== 재현율: 영어 단어 + 보류 한국어 단어 (영어 단어 4,000쌍)")
    for name, pool in groups.items():
        sample = [(rng.choice(pool), rng.choice(ko_te_clean)) for _ in range(4000)]
        ok = {}
        for m in MODES:
            n = 0
            for s, w in sample:
                sp = hit(s + ko_to_en(w), m)
                n += sp is not None and sp.stem.lower() == s.lower() and en_to_ko(sp.tail) == w
            ok[m] = n / len(sample)
        print(f"  {name}: 후보 {len(pool)}개, 영문 모드 {ok['en']:.3f}, 한글 모드 {ok['ko']:.3f}")

    print("== 오탐")
    hits: dict[str, set[str]] = {}
    for w in ko_clean:
        for m in MODES:
            if hit(ko_to_en(w), m):
                hits.setdefault(w, set()).add(m)
    wt = sum(ko_counts.get(w, 0) for w in hits)
    shown = sorted(hits, key=lambda w: -ko_counts.get(w, 0))[:8]
    print(f"  한국어 어절(온전한 한글) {len(hits)}/{len(ko_clean)}개, 토큰 가중 {wt / total:.6f}: "
          + " ".join(f"{w}({hit(ko_to_en(w), sorted(hits[w])[0]).stem}+)" for w in shown))
    oov = [w for w in en_te if w.isalpha()]
    bad = [w for w in oov if any(hit(w, m) for m in MODES)]
    print(f"  보류 영어 단어 {len(bad)}/{len(oov)}개: {' '.join(bad[:8])}")
    pool = [w for w in en_lm + en_tr if 3 <= len(w) <= 8 and w.isalpha()]
    comp = [rng.choice(pool) + rng.choice(pool) for _ in range(20000)]
    comp = [c for c in comp if c not in lex.english]
    bad = [c for c in comp if any(hit(c, m) for m in MODES)]
    print(f"  영어 단어 두 개를 이은 복합어 {len(bad)}/{len(comp)}개: {' '.join(bad[:8])}")
    print("== 예")
    for keys in ("ciekehfaus", "cifhgks", "PRdhfflrh", "prdhfflrh", "apighcnf", "aleTmqnsek", "corlmdma", "cifh", "cieke"):
        print("  " + "  ".join(f"[{m}] {keys} -> {sp.stem}+{en_to_ko(sp.tail)}" if (sp := lex.split(keys, m, det)) else f"[{m}] {keys} -> 그대로"
                                for m in MODES))


if __name__ == "__main__":
    main()
