import sys

from .engine import en_to_ko, ko_to_en

if __name__ == "__main__":
    text = " ".join(sys.argv[1:]) or sys.stdin.read().rstrip("\n")
    print(f"en->ko: {en_to_ko(text)}")
    print(f"ko->en: {ko_to_en(text)}")
