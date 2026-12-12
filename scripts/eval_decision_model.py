#!/usr/bin/env python3
"""결정 트리와 llama.cpp 결정 모델을 같은 평가 샘플에서 비교함.

    llama serve -hf ggml-org/Kev-4B-GGUF:Q8_0 --port 18080 --host 127.0.0.1
    python3 scripts/eval_decision_model.py --prompts v2,split --n 100
"""
from __future__ import annotations

import argparse
import random
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402
from julia_probe import Client  # noqa: E402

from autolang.detector import Detector  # noqa: E402
from autolang.engine import ko_to_en  # noqa: E402


def report(name: str, scores: list[float], labels: list[int], median_ms: float | None = None) -> None:
    def acc(t: float) -> float:
        return sum((s >= t) == (y == 1) for s, y in zip(scores, labels)) / len(labels)

    pos = [s for s, y in zip(scores, labels) if y]
    neg = [s for s, y in zip(scores, labels) if not y]
    auc = sum((p > q) + 0.5 * (p == q) for p in pos for q in neg) / (len(pos) * len(neg))
    best_t = max((i / 100 for i in range(1, 100)), key=acc)
    line = f"{name:<6} acc@0.5={acc(0.5):.3f} best_acc={acc(best_t):.3f}@{best_t:.2f} AUC={auc:.3f}"
    if median_ms is not None:
        line += f" median={median_ms:.0f}ms"
    print(line)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:18080/v1/systemone")
    ap.add_argument("--prompts", default="split")
    ap.add_argument("--n", type=int, default=100, help="KO/EN 각각의 샘플 수")
    ap.add_argument("--seed", type=int, default=1)
    args = ap.parse_args()

    ko = train.load_words(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en = train.load_words(train.ROOT / "data/en/en_50k.txt", train.EN_WORD)
    _, _, ko_test = train.split(ko)
    _, _, en_test = train.split(en)
    rng = random.Random(args.seed)
    keys = [ko_to_en(w) for w in rng.sample(ko_test, args.n)] + rng.sample(en_test, args.n)
    labels = [1] * args.n + [0] * args.n

    det = Detector.load(ROOT / "models/detector.json")
    # 트리는 입력 모드를 받으므로 영문 모드에서 친 것으로 보고 비교함
    report("tree", [det.predict(k, "en").p_ko for k in keys], labels)

    client = Client(args.url)
    for prompt in args.prompts.split(","):
        scores, times = [], []
        for k in keys:
            t0 = time.perf_counter()
            scores.append(client.p_ko(prompt, k))
            times.append((time.perf_counter() - t0) * 1000)
        report(prompt, scores, labels, sorted(times)[len(times) // 2])


if __name__ == "__main__":
    main()
