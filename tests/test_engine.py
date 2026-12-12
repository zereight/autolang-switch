import unittest

from autolang import en_to_ko, ko_to_en
from autolang.engine import unstick_shift


class EngineTest(unittest.TestCase):
    CASES = [
        ("dkssud", "안녕"),
        ("gksrmf", "한글"),
        ("rkskek", "가나다"),
        ("dkssudgktpdy", "안녕하세요"),
        ("rhk", "과"),
        ("fkdlsh", "라이노"),
        ("qkqh", "바보"),
        ("ekfr", "닭"),
        ("ekfrk", "달가"),
        ("Rkxlr", "까틱"),
        ("hello", "ㅗ디ㅣㅐ"),
    ]

    def test_en_to_ko(self):
        for en, ko in self.CASES:
            with self.subTest(en=en):
                self.assertEqual(en_to_ko(en), ko)

    def test_roundtrip(self):
        for _, ko in self.CASES:
            with self.subTest(ko=ko):
                self.assertEqual(en_to_ko(ko_to_en(ko)), ko)

    def test_passthrough(self):
        self.assertEqual(en_to_ko("dkssud 123!"), "안녕 123!")


class UnstickShiftTest(unittest.TestCase):
    def test_uppercase_after_a_shift_key_is_lowered(self):
        # Shift가 눌린 채 이어 친 글자: 쌍자음(R, T, E ...) 뒤의 대문자
        for stuck, released in (("soRJ", "soRj"), ("goTDj", "goTdj"), ("EKfk", "Ekfk"), ("slRJdi", "slRjdi"),
                                ("wlsWK", "wlsWk"), ("RJwu", "Rjwu")):
            with self.subTest(stuck=stuck):
                self.assertEqual(unstick_shift(stuck), released)
                self.assertEqual(en_to_ko(stuck), en_to_ko(released))  # 한글로 읽는 결과는 같음

    def test_only_the_run_that_starts_with_a_shift_key(self):
        self.assertEqual(unstick_shift("RJdK"), "RjdK")  # d가 이어짐을 끊어서 K는 Shift 키에서 이어진 게 아님
        self.assertEqual(unstick_shift("JSON"), "JSON")  # 약어 JSON은 QWERTOP로 시작하지 않음
        self.assertEqual(unstick_shift("GitHub"), "GitHub")
        self.assertEqual(unstick_shift("useState"), "useState")

    def test_tokens_without_lowercase_are_left_alone(self):
        for token in ("TLS", "TODO", "RJ", "REST", "RHAI"):
            with self.subTest(token=token):
                self.assertEqual(unstick_shift(token), token)

    def test_plain_input_is_unchanged(self):
        for token in ("", "sorj", "soRj", "dkssud", "Reactrk", "a-B"):
            with self.subTest(token=token):
                self.assertEqual(unstick_shift(token), token)


if __name__ == "__main__":
    unittest.main()
