#!/usr/bin/env python3
"""진단 사례를 실제 키 입력 없이 `autolang type`(앱과 같은 Session 경로)으로 돌려 autolang-bench와 같은 형식으로 저장함.

    cd mac && xcrun swift build -c release --product autolang && cd ..
    python3 scripts/diag_offline.py --out models/bench/diag-autolang-offline.json

화면을 쓰지 않으므로 다른 창이 맨 앞을 가져가도 멈추지 않음. 사례마다 키를 치고 공백을 친 뒤 입력칸 글자를 읽음.
앱 수준의 동작(배운 단어, 앱별 끄기, 입력 소스 넘겨받기)은 들어가지 않음.
"""
from __future__ import annotations

import argparse
import json
import subprocess
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cases", type=Path, default=ROOT / "models/diag_cases.json")
    ap.add_argument("--out", type=Path, default=ROOT / "models/bench/diag-autolang-offline.json")
    ap.add_argument("--model", type=Path, default=ROOT / "models/detector.json")
    ap.add_argument("--bin", type=Path, default=ROOT / "mac/.build/release/autolang")
    args = ap.parse_args()
    cases = json.loads(args.cases.read_text(encoding="utf-8"))

    def run(c: dict) -> dict:
        out = subprocess.run(
            [str(args.bin), "--model", str(args.model), "--mode", c["mode"], "type", c["keys"] + " "],
            capture_output=True, text=True, check=True,
        ).stdout
        got = out.rsplit("[mode", 1)[0].strip()
        return {**c, "got": got, "ok": got == c["expected"]}

    with ThreadPoolExecutor(8) as ex:
        results = list(ex.map(run, cases))
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(results, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"{sum(r['ok'] for r in results)}/{len(results)} ok -> {args.out}")


if __name__ == "__main__":
    main()
