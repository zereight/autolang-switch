import unittest

from autolang import tree


class TreeTest(unittest.TestCase):
    def test_separable_threshold(self):
        X = [[float(i)] for i in range(100)]
        y = [1 if i >= 60 else 0 for i in range(100)]
        root = tree.fit(X, y, max_depth=3, min_leaf=5)
        self.assertEqual(root.feature, 0)
        self.assertAlmostEqual(root.threshold, 59.5)
        self.assertLess(tree.predict_proba(root, [10.0]), 0.1)
        self.assertGreater(tree.predict_proba(root, [90.0]), 0.9)

    def test_roundtrip_dict(self):
        X = [[float(i), float(i % 7)] for i in range(200)]
        y = [1 if i % 7 > 3 else 0 for i in range(200)]
        root = tree.fit(X, y, max_depth=4, min_leaf=5)
        clone = tree.from_dict(tree.to_dict(root))
        for x in X:
            self.assertEqual(tree.predict_proba(root, x), tree.predict_proba(clone, x))


if __name__ == "__main__":
    unittest.main()
