#!/usr/bin/env python3
"""정답 라벨이 없는 입력에 결정 모델(교사)의 P(KO)를 붙여 data/teacher.jsonl에 저장함.

    llama serve -hf ggml-org/Kev-4B-GGUF:Q8_0 --port 18080 --host 127.0.0.1
    python3 scripts/label_with_teacher.py --identifiers-from /path/to/python3.12/lib

입력 묶음:
  pair       모든 영문 소문자 2글자 (사전 단어 제외)
  pair_dict  자음 키만으로 된 2글자 중 영어 사전에 있는 것 (zz, gg, dd 등). 사전 라벨과 교사 라벨을 비교함
  consonant  자음 키만으로 된 3~4글자 (ㅋㅋㅋ, ㅇㅋㄷ 같은 채팅 표현 후보)
  ident      소스 코드에서 뽑은 식별자 (사전 단어 제외). 정답은 en이므로 교사 품질 확인에도 씀
"""
from __future__ import annotations

import argparse
import itertools
import json
import random
import re
import string
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402
from julia_probe import Client  # noqa: E402

from autolang.engine import KEY_TO_JAMO, en_to_ko  # noqa: E402

CONSONANT_KEYS = [k for k in string.ascii_lowercase if "ㄱ" <= KEY_TO_JAMO[k] <= "ㅎ"]
IDENT = re.compile(r"\b[A-Za-z]{2,14}\b")


def identifiers(src: Path, limit: int, rng: random.Random, skip: set[str]) -> list[str]:
    counts: dict[str, int] = {}
    for path in sorted(src.rglob("*.py")):
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for tok in IDENT.findall(text):
            counts[tok] = counts.get(tok, 0) + 1
    # 여러 번 나온 식별자만 씀
    pool = sorted(t for t, c in counts.items() if c >= 5 and t.lower() not in skip)
    return rng.sample(pool, min(limit, len(pool)))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:18080/v1/systemone")
    ap.add_argument("--identifiers-from", type=Path, required=True)
    ap.add_argument("--ident", type=int, default=600)
    ap.add_argument("--consonant", type=int, default=400)
    ap.add_argument("--out", type=Path, default=ROOT / "data/teacher.jsonl")
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--seed", type=int, default=0)
    args = ap.parse_args()

    rng = random.Random(args.seed)
    en_vocab = set(train.load_words(train.ROOT / "data/en/en_50k.txt", train.EN_WORD))
    ko_vocab = set(train.load_words(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD))

    def unlabeled(keys: str) -> bool:
        return keys.lower() not in en_vocab and en_to_ko(keys) not in ko_vocab

    items: list[tuple[str, str]] = []
    items += [("pair", a + b) for a, b in itertools.product(string.ascii_lowercase, repeat=2) if unlabeled(a + b)]
    items += [("pair_dict", a + b) for a, b in itertools.product(CONSONANT_KEYS, repeat=2) if a + b in en_vocab]
    consonant = sorted(
        {"".join(rng.choice(CONSONANT_KEYS) for _ in range(rng.choice((3, 4)))) for _ in range(args.consonant * 2)}
    )
    items += [("consonant", k) for k in rng.sample(consonant, min(args.consonant, len(consonant))) if unlabeled(k)]
    items += [("ident", k) for k in identifiers(args.identifiers_from, args.ident, rng, en_vocab) if unlabeled(k)]

    done: set[str] = set()
    if args.out.exists():
        done = {json.loads(line)["keys"] for line in args.out.read_text(encoding="utf-8").splitlines()}
    todo = [(g, k) for g, k in dict((k, (g, k)) for g, k in items).values() if k not in done]
    print(f"items={len(items)} cached={len(done)} todo={len(todo)}", flush=True)

    client = Client(args.url)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("a", encoding="utf-8") as f, ThreadPoolExecutor(args.workers) as pool:
        for n, (group, keys, p) in enumerate(
            pool.map(lambda gk: (gk[0], gk[1], client.p_ko("split", gk[1])), todo), 1
        ):
            f.write(json.dumps({"group": group, "keys": keys, "p_ko": p}, ensure_ascii=False) + "\n")
            if n % 200 == 0:
                f.flush()
                print(f"  {n}/{len(todo)}", flush=True)


if __name__ == "__main__":
    main()
