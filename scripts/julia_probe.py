#!/usr/bin/env python3
"""llama.cpp /v1/systemone 결정 모델이 키 입력의 의도 언어를 맞히는지 시험함.

    llama serve -hf ggml-org/Julia-1-GGUF:Q8_0 --port 18080 --host 127.0.0.1
    python3 scripts/julia_probe.py [--url URL] [--prompt v1|v2|split|ko] [keys ...]
"""
from __future__ import annotations

import argparse
import json
import sys
import time
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from autolang.engine import en_to_ko  # noqa: E402

DEFAULT_CASES = [
    "typesafe", "jev", "useState", "kubectl", "npm", "hello",
    "dkssud", "gksrmf", "rkatkgkqslek", "rmsid", "tkfkd",
    "zz", "gg", "shrek", "tofu", "go", "rk",
]

V1 = {
    "type": "choice",
    "instructions": "A user typed these keys without switching the keyboard language. Which text did the user mean to type?",
    "criteria": {
        "ko": "The Korean text: the user meant Korean but the keyboard was in English mode.",
        "en": "The typed keys as they are: an English word, a code identifier, a command, or an abbreviation.",
    },
}
V2 = {
    "type": "choice",
    "instructions": "Which of the two strings is a real word or expression that a person would type?",
    "criteria": {
        "ko": "The hangul string is a real Korean word or chat expression such as ㅋㅋ, ㅎㅎ, ㅠㅠ.",
        "en": "The keys string is a real English word, name, command, code identifier, or abbreviation.",
    },
}
KO = {
    "type": "choice",
    "instructions": "사용자가 한영 전환을 하지 않고 입력했음. 사용자가 실제로 입력하려던 것은 어느 쪽임?",
    "criteria": {
        "ko": "한글 쪽: 뜻이 있는 한국어 단어나 ㅋㅋ, ㅎㅎ 같은 채팅 표현",
        "en": "영문 쪽: 영어 단어, 이름, 명령어, 코드 식별자, 약어",
    },
}
SPLIT_KO = {"type": "noul", "instructions": "Is this text a real Korean word, phrase, or chat expression (like ㅋㅋ or ㅎㅎ)?"}
SPLIT_EN = {"type": "noul", "instructions": "Is this text a real English word, name, command, code identifier, or abbreviation?"}


MODE_NAME = {"en": "English", "ko": "Korean (hangul)"}
SWITCH = {
    "type": "noul",
    "instructions": (
        "A user typed keys on a keyboard set to input_mode. Did the user type in the wrong keyboard mode, "
        "so that if_switched is what they meant? Korean chat expressions such as ㅋㅋ or ㅎㅎ typed in Korean mode, "
        "and English words, commands or code identifiers typed in English mode, are not mistakes."
    ),
}


class Client:
    def __init__(self, url: str, model: str | None = None, api_key: str | None = None):
        self.url = url
        self.model = model
        self.api_key = api_key
        self.input_tokens = 0

    def ask(self, state: object, questions: dict) -> dict:
        payload: dict = {"state": state, "questions": questions}
        if self.model:
            payload["model"] = self.model
        headers = {"Content-Type": "application/json"}
        if self.api_key:
            headers["Authorization"] = f"Bearer {self.api_key}"
        req = urllib.request.Request(self.url, json.dumps(payload).encode(), headers)
        with urllib.request.urlopen(req, timeout=60) as resp:
            data = json.load(resp)
        self.input_tokens += (data.get("usage") or {}).get("input_tokens", 0)
        return data["answers"]

    def p_switch(self, keys: str, mode: str) -> float:
        """입력 모드까지 보여 주고, 잘못된 모드로 쳤을 확률을 직접 물음."""
        ko = en_to_ko(keys)
        shown, switched = (keys, ko) if mode == "en" else (ko, keys)
        state = {"input_mode": MODE_NAME[mode], "on_screen": shown, "if_switched": switched}
        return self.ask(state, {"q": SWITCH})["q"]["noul"]

    def p_ko(self, prompt: str, keys: str) -> float:
        ko = en_to_ko(keys)
        if prompt == "v1":
            return self.ask({"keys": keys, "hangul": ko}, {"q": V1})["q"]["probabilities"]["ko"]
        if prompt == "v2":
            return self.ask({"keys": keys, "hangul": ko}, {"q": V2})["q"]["probabilities"]["ko"]
        if prompt == "ko":
            return self.ask(f"영문: {keys}\n한글: {ko}", {"q": KO})["q"]["probabilities"]["ko"]
        if prompt == "split":
            ko_word = self.ask(ko, {"q": SPLIT_KO})["q"]["noul"]
            en_word = self.ask(keys, {"q": SPLIT_EN})["q"]["noul"]
            return ko_word / (ko_word + en_word)
        raise ValueError(prompt)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--url", default="http://127.0.0.1:18080/v1/systemone")
    ap.add_argument("--prompt", default="v1", choices=["v1", "v2", "split", "ko"])
    ap.add_argument("keys", nargs="*")
    args = ap.parse_args()
    client = Client(args.url)
    for keys in args.keys or DEFAULT_CASES:
        t0 = time.perf_counter()
        p = client.p_ko(args.prompt, keys)
        ms = (time.perf_counter() - t0) * 1000
        print(f"{keys:<14} {en_to_ko(keys):<10} P(ko)={p:.3f}  {ms:6.1f}ms")


if __name__ == "__main__":
    main()
