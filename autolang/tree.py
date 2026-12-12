"""이진 분류용 CART 결정 트리 (지니 불순도)."""
from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass


@dataclass
class Node:
    counts: tuple[int, int]  # (EN, KO) 학습 샘플 수
    feature: int = -1
    threshold: float = 0.0
    left: Node | None = None
    right: Node | None = None

    @property
    def is_leaf(self) -> bool:
        return self.feature < 0


def _gini(pos: int, n: int) -> float:
    if n == 0:
        return 0.0
    p = pos / n
    return 2.0 * p * (1.0 - p)


def _best_split(
    X: Sequence[Sequence[float]], y: Sequence[int], idx: list[int], min_leaf: int
) -> tuple[int, float]:
    n = len(idx)
    pos_total = sum(y[i] for i in idx)
    best_imp = n * _gini(pos_total, n)
    best: tuple[int, float] = (-1, 0.0)
    for f in range(len(X[0])):
        order = sorted(idx, key=lambda i: X[i][f])
        pos_left = 0
        for k in range(1, n):
            pos_left += y[order[k - 1]]
            if k < min_leaf or n - k < min_leaf:
                continue
            a, b = X[order[k - 1]][f], X[order[k]][f]
            if a == b:
                continue
            imp = k * _gini(pos_left, k) + (n - k) * _gini(pos_total - pos_left, n - k)
            if imp < best_imp - 1e-9:
                best_imp, best = imp, (f, (a + b) / 2.0)
    return best


def fit(X: Sequence[Sequence[float]], y: Sequence[int], max_depth: int = 6, min_leaf: int = 20) -> Node:
    def build(idx: list[int], depth: int) -> Node:
        pos = sum(y[i] for i in idx)
        node = Node(counts=(len(idx) - pos, pos))
        if depth >= max_depth or pos in (0, len(idx)):
            return node
        f, thr = _best_split(X, y, idx, min_leaf)
        if f < 0:
            return node
        node.feature, node.threshold = f, thr
        node.left = build([i for i in idx if X[i][f] <= thr], depth + 1)
        node.right = build([i for i in idx if X[i][f] > thr], depth + 1)
        return node

    return build(list(range(len(X))), 0)


def leaf_for(node: Node, x: Sequence[float]) -> Node:
    while not node.is_leaf:
        assert node.left is not None and node.right is not None
        node = node.left if x[node.feature] <= node.threshold else node.right
    return node


def predict_proba(node: Node, x: Sequence[float]) -> float:
    """KO일 확률. 표본이 적은 잎은 0.5 쪽으로 당김 (라플라스 평활화)."""
    en, ko = leaf_for(node, x).counts
    return (ko + 1) / (en + ko + 2)


def to_dict(node: Node) -> dict:
    d: dict = {"counts": list(node.counts)}
    if not node.is_leaf:
        assert node.left is not None and node.right is not None
        d.update(feature=node.feature, threshold=node.threshold, left=to_dict(node.left), right=to_dict(node.right))
    return d


def from_dict(d: dict) -> Node:
    node = Node(counts=(d["counts"][0], d["counts"][1]))
    if "feature" in d:
        node.feature, node.threshold = d["feature"], d["threshold"]
        node.left, node.right = from_dict(d["left"]), from_dict(d["right"])
    return node


def describe(node: Node, names: Sequence[str], indent: str = "") -> str:
    en, ko = node.counts
    if node.is_leaf:
        return f"{indent}-> P(KO)={(ko + 1) / (en + ko + 2):.3f} (en={en}, ko={ko})\n"
    assert node.left is not None and node.right is not None
    name = names[node.feature]
    return (
        f"{indent}{name} <= {node.threshold:.3f}\n"
        + describe(node.left, names, indent + "  ")
        + f"{indent}{name} > {node.threshold:.3f}\n"
        + describe(node.right, names, indent + "  ")
    )
