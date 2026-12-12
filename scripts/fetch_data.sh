#!/usr/bin/env bash
# hermitdave/FrequencyWords (OpenSubtitles 2018, CC-BY-SA-4.0) 단어 빈도 목록과
# e9t/nsmc (네이버 영화 리뷰, CC0) 리뷰 원문, 개발 용어 출처인 Homebrew formula/cask API (BSD-2-Clause)와
# GitHub Linguist languages.yml (MIT)을 받음.
set -euo pipefail
cd "$(dirname "$0")/.."
base=https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018
mkdir -p data/ko data/en data/nsmc data/dev
curl -fsSL -o data/ko/ko_50k.txt "$base/ko/ko_50k.txt"
curl -fsSL -o data/en/en_50k.txt "$base/en/en_50k.txt"
curl -fsSL -o data/nsmc/ratings.txt https://raw.githubusercontent.com/e9t/nsmc/master/ratings.txt
curl -fsSL -o data/dev/formula.json https://formulae.brew.sh/api/formula.json
curl -fsSL -o data/dev/cask.json https://formulae.brew.sh/api/cask.json
curl -fsSL -o data/dev/languages.yml https://raw.githubusercontent.com/github-linguist/linguist/main/lib/linguist/languages.yml
python3 -I scripts/build_nsmc_words.py
python3 -I scripts/build_dev_words.py
