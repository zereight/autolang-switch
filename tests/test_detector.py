import unittest
from pathlib import Path

from autolang.detector import Detector

MODEL = Path(__file__).resolve().parent.parent / "models/detector.json"


@unittest.skipUnless(MODEL.exists(), "run scripts/fetch_data.sh && python3 scripts/train.py first")
class DetectorTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.det = Detector.load(MODEL)

    def assertIntended(self, keys, mode, expected):
        self.assertEqual(self.det.predict(keys, mode).intended, expected, f"{keys} in {mode} mode")

    def test_chat_keys_follow_current_mode(self):
        for keys in ("zz", "gg", "bb", "ss", "ee", "rt"):
            self.assertIntended(keys, "en", "en")
            self.assertIntended(keys, "ko", "ko")

    def test_english_and_dev_terms_stay_in_english_mode(self):
        for keys in ("typesafe", "jev", "useState", "kubectl", "npm", "cd", "we"):
            self.assertIntended(keys, "en", "en")

    def test_korean_typed_in_english_mode_switches(self):
        for keys in ("dkssud", "gksrmf", "dkssudgktpdy", "rkatkgkqslek"):
            self.assertIntended(keys, "en", "ko")

    def test_english_typed_in_korean_mode_switches(self):
        for keys in ("typesafe", "hello", "localhost"):
            self.assertIntended(keys, "ko", "en")

    def test_shift_held_after_a_double_consonant_still_switches(self):
        # 쌍자음 뒤에 Shift가 눌린 채 이어 치면 J, DJ 같은 대문자가 나옴. 대문자 약어로 보고 영어로 두면 안 됨
        for keys in ("goTDj", "EKfk", "wlsWK", "slRJdi"):
            self.assertIntended(keys, "en", "ko")
            self.assertIntended(keys, "ko", "ko")

    def test_all_caps_acronyms_are_not_released(self):
        for keys in ("TLS", "TODO", "REST", "JSON", "GitHub"):
            self.assertIntended(keys, "en", "en")

    def test_short_english_restored_in_ko_mode(self):
        # 한글 모드로 친 ci=챠, the=솓은 트리가 못 바꾸지만(0.23) 사전 규칙이 영어로 되돌림
        lex = self.det.lexicon
        for keys in ("ci", "the", "and", "for"):
            self.assertTrue(lex.short_english(keys, "ko"), keys)
        for keys in ("go", "do", "to", "eh"):  # 해, 애, 새, 도: 흔한 한국어라 건드리지 않음
            self.assertFalse(lex.short_english(keys, "ko"), keys)

    def test_short_ambiguous_keeps_mode(self):
        for keys in ("go", "rk"):
            self.assertIntended(keys, "en", "en")
            self.assertIntended(keys, "ko", "ko")

    def test_prefix_tree_switches_while_typing_only_when_sure(self):
        if self.det.prefix_root is None:
            self.skipTest("model has no prefix tree")
        p = self.det.prefix_p_ko
        self.assertGreaterEqual(p("dkss", "en"), self.det.prefix_switch_at)  # 안ㄴ
        self.assertLessEqual(p("hell", "ko"), 1 - self.det.prefix_switch_at)  # ㅗ디ㅣ
        self.assertGreater(p("aled", "ko"), 1 - self.det.prefix_switch_at)  # 믿ㅇ (믿었지를 치는 중): 영어로 안 바꿈
        self.assertLess(p("godsp", "en"), self.det.prefix_switch_at)  # godspeed를 치는 중

    def test_old_model_without_prefix_tree(self):
        import json
        import tempfile
        d = json.loads(MODEL.read_text(encoding="utf-8"))
        d.pop("prefix", None)
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as f:
            json.dump(d, f)
        old = Detector.load(f.name)
        Path(f.name).unlink()
        self.assertIsNone(old.prefix_p_ko("dkss", "en"))


if __name__ == "__main__":
    unittest.main()
