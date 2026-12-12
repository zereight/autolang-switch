"""보간 평활화를 적용한 문자 n-gram 언어 모델."""
from __future__ import annotations

import math
from collections import Counter
from collections.abc import Iterable


class CharNgram:
    def __init__(self, order: int = 3, lambdas: tuple[float, ...] = (0.1, 0.3, 0.6), alpha: float = 0.5):
        if len(lambdas) != order:
            raise ValueError("lambdas must have one weight per order")
        self.order = order
        self.lambdas = lambdas
        self.alpha = alpha
        self.grams: list[dict[str, int]] = [{} for _ in range(order + 1)]
        self.contexts: list[dict[str, int]] = [{} for _ in range(order + 1)]
        self.vocab_size = 2

    def _padded(self, text: str) -> str:
        return "^" * (self.order - 1) + text + "$"

    def fit(self, texts: Iterable[str]) -> CharNgram:
        grams = [Counter() for _ in range(self.order + 1)]
        contexts = [Counter() for _ in range(self.order + 1)]
        chars: set[str] = set()
        for text in texts:
            chars.update(text)
            s = self._padded(text)
            for i in range(self.order - 1, len(s)):
                for m in range(1, self.order + 1):
                    g = s[i - m + 1 : i + 1]
                    grams[m][g] += 1
                    contexts[m][g[:-1]] += 1
        self.grams = [dict(c) for c in grams]
        self.contexts = [dict(c) for c in contexts]
        # 학습 문자 + 종료 기호 + 미등록 문자
        self.vocab_size = len(chars) + 2
        return self

    def avg_logprob(self, text: str, end: bool = True) -> float:
        """글자당 평균 로그 확률. end=False면 끝 기호($)를 빼고 계산함 (치는 중인 단어의 앞부분용)."""
        s = self._padded(text) if end else self._padded(text)[:-1]
        total = 0.0
        for i in range(self.order - 1, len(s)):
            p = 0.0
            for m, lam in zip(range(1, self.order + 1), self.lambdas):
                g = s[i - m + 1 : i + 1]
                num = self.grams[m].get(g, 0) + self.alpha
                den = self.contexts[m].get(g[:-1], 0) + self.alpha * self.vocab_size
                p += lam * num / den
            total += math.log(p)
        return total / max(len(s) - self.order + 1, 1)

    def to_dict(self) -> dict:
        return {
            "order": self.order,
            "lambdas": list(self.lambdas),
            "alpha": self.alpha,
            "vocab_size": self.vocab_size,
            "grams": self.grams,
            "contexts": self.contexts,
        }

    @classmethod
    def from_dict(cls, d: dict) -> CharNgram:
        lm = cls(d["order"], tuple(d["lambdas"]), d["alpha"])
        lm.vocab_size = d["vocab_size"]
        lm.grams = d["grams"]
        lm.contexts = d["contexts"]
        return lm
