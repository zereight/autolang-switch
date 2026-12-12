#!/usr/bin/env python3
"""배포 모델의 트리, 언어 모델, 앞부분 트리는 그대로 두고 사전(lexicon)만 지금 코드로 다시 만듦.

    python3 scripts/rebuild_lexicon.py models/detector.json models/detector-new.json

사전 규칙만 바꾼 변경(새 목록, 상수)을 모델에 넣을 때 씀. train.py로 다시 학습하면 Homebrew 개발 용어 데이터가
매일 바뀌어서 트리와 언어 모델도 같이 바뀌고, 사전과 상관없는 판정이 달라짐. 영어 단어 목록은 원래 모델의 사전에서 가져오므로
데이터 변화가 들어오지 않음. 한국어 목록과 빈도는 고정된 data/ko, data/en 파일을 씀 (scripts/fetch_data.sh).
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402

from autolang.detector import Detector  # noqa: E402
from autolang.lexicon import Lexicon  # noqa: E402


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("src", type=Path)
    ap.add_argument("out", type=Path)
    args = ap.parse_args()
    det = Detector.load(args.src)
    en_words = sorted(set(json.loads(args.src.read_text())["lexicon"]["english"]))
    ko = ROOT / "data/ko/ko_50k.txt"
    ko_words = train.load_ko_words(ko, [ROOT / "data/ko/nsmc_words.txt"])
    det.lexicon = Lexicon.build(
        en_words, ko_words,
        ko_counts=train.load_counts_file(ko, train.KO_WORD),
        en_counts=train.load_counts_file(ROOT / "data/en/en_50k.txt", train.EN_WORD),
        chat_counts=train.load_counts_file(ROOT / "data/ko/nsmc_words.txt", train.KO_TOKEN),
    )
    det.save(args.out)
    print(f"saved {args.out}: english={len(det.lexicon.english)} short_en={len(det.lexicon.short_en)}"
          f" free_stems={len(det.lexicon.free_stems)} dev_abbr={len(det.lexicon.dev_abbr)}")


if __name__ == "__main__":
    main()
