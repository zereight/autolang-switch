#!/usr/bin/env python3
"""System One 결정 모델(OpenRouter Jev, 로컬 llama.cpp 등)을 입력 모드 기준으로 결정 트리와 비교함.

    OPENROUTER_API_KEY=... python3 scripts/eval_jev.py --n 100
    python3 scripts/eval_jev.py --url http://127.0.0.1:18080/v1/systemone --model "" --n 10   # 로컬 서버

평가: 평가 세트에서 KO 단어 n개, EN 단어 n개, 임의 문자열 n/2개를 뽑아 영문/한글 두 모드에서 판정함.
- split: 한글/영문 문자열을 따로 "실제 단어임?"으로 묻고 P(KO)를 만든 뒤, 반대 모드일 확률이 임계값 이상이면 바꿈
- mode: 입력 모드를 함께 보여 주고 잘못된 모드로 쳤는지 직접 물음
"""
from __future__ import annotations

import argparse
import os
import random
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402
from julia_probe import Client  # noqa: E402

from autolang.detector import Detector  # noqa: E402

THRESHOLDS = (0.5, 0.6, 0.7, 0.8, 0.9)


def build_samples(n: int, seed: int) -> tuple[list[tuple[str, int]], list[str]]:
    ko = train.load_words(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en = train.load_words(train.ROOT / "data/en/en_50k.txt", train.EN_WORD)
    _, _, ko_test = train.split(ko)
    _, _, en_test = train.split(en)
    rng = random.Random(seed)
    words = train.word_keys(rng.sample(ko_test, n), rng.sample(en_test, n), rng)
    noise = train.noise_strings(n // 2, set(en), set(ko), rng)
    return words, noise


def summarize(name: str, switch: dict[tuple[str, str], bool], words: list[tuple[str, int]], noise: list[str]) -> None:
    parts = []
    for mode in ("en", "ko"):
        label = int(mode == "ko")
        right = [k for k, y in words if y == label]
        wrong = [k for k, y in words if y != label]
        keep_right = sum(not switch[k, mode] for k in right) / len(right)
        keep_noise = sum(not switch[k, mode] for k in noise) / len(noise)
        switch_wrong = sum(switch[k, mode] for k in wrong) / len(wrong)
        parts.append(f"[{mode}] keep {keep_right:.3f} noise {keep_noise:.3f} switch {switch_wrong:.3f}")
    print(f"  {name:<14} " + "  ".join(parts))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="https://openrouter.ai/api/v1/systemone")
    ap.add_argument("--model", default="~typesafe/jev-latest", help="빈 문자열이면 model 필드를 보내지 않음")
    ap.add_argument("--key-file", type=Path, help="API 키 파일. 없으면 OPENROUTER_API_KEY 환경 변수")
    ap.add_argument("--prompts", default="split,mode")
    ap.add_argument("--n", type=int, default=100)
    ap.add_argument("--workers", type=int, default=4)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--price", type=float, default=0.042, help="입력 100만 토큰당 달러")
    args = ap.parse_args()

    key = args.key_file.read_text().strip() if args.key_file else os.environ.get("OPENROUTER_API_KEY")
    if "openrouter.ai" in args.url and not key:
        sys.exit("OPENROUTER_API_KEY 또는 --key-file이 필요함")
    client = Client(args.url, model=args.model or None, api_key=key)

    words, noise = build_samples(args.n, args.seed)
    keys_all = [k for k, _ in words] + noise
    queries = [(k, m) for k in keys_all for m in ("en", "ko")]
    print(f"samples: {len(words)} words + {len(noise)} noise, each in both modes")

    det = Detector.load(ROOT / "models/detector.json")
    summarize("tree", {(k, m): det.predict(k, m).switch for k, m in queries}, words, noise)

    for prompt in args.prompts.split(","):
        t0 = time.perf_counter()
        tokens0 = client.input_tokens
        with ThreadPoolExecutor(args.workers) as pool:
            if prompt == "split":
                p_ko = dict(zip(keys_all, pool.map(lambda k: client.p_ko("split", k), keys_all)))
                for t in THRESHOLDS:
                    sw = {(k, m): (p_ko[k] if m == "en" else 1 - p_ko[k]) >= t for k, m in queries}
                    summarize(f"split@{t}", sw, words, noise)
            elif prompt == "mode":
                p_sw = dict(zip(queries, pool.map(lambda q: client.p_switch(*q), queries)))
                for t in THRESHOLDS:
                    summarize(f"mode@{t}", {q: p >= t for q, p in p_sw.items()}, words, noise)
            else:
                raise ValueError(prompt)
        tokens = client.input_tokens - tokens0
        print(
            f"  {prompt}: {time.perf_counter() - t0:.0f}s, input tokens {tokens}"
            f" (~${tokens * args.price / 1e6:.4f} at ${args.price}/M)"
        )


if __name__ == "__main__":
    main()
