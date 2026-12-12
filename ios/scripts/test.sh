#!/usr/bin/env bash
# 시뮬레이터에서 iOS 시험을 모두 돌림.
#   1) 단위 시험: mac/Tests의 코어 시험(iOS에서 그대로) + 키보드 입력 로직(TypingBridge)
#   2) 키보드 UI 시험: 설정 앱에서 Autolang 키보드를 켜고, 실제 확장으로 키를 눌러 결과를 확인
#   기본 시뮬레이터는 iOS 18.6의 iPhone 16. 바꾸려면 DEST="platform=iOS Simulator,name=iPhone 16,OS=18.6" ./scripts/test.sh
#   (iOS 26.0 시뮬레이터 런타임은 UI 시험 러너가 설치되지 않아 확인하지 못함)
set -euo pipefail
cd "$(dirname "$0")/.."
[ -f ../models/detector.json ] || { echo "missing ../models/detector.json: run scripts/train.py first" >&2; exit 1; }
command -v xcodegen >/dev/null || { echo "xcodegen이 필요함: brew install xcodegen" >&2; exit 1; }
dest=${DEST:-"platform=iOS Simulator,name=iPhone 16,OS=18.6"}
common=(-project Autolang.xcodeproj -destination "$dest" -derivedDataPath build)

xcodegen generate --spec project.yml
xcodebuild test -scheme Autolang "${common[@]}" CODE_SIGNING_ALLOWED=NO | grep -E "error:|' failed|Executed [0-9]+ tests.*\) seconds$|\*\* TEST" | tail -12
xcodebuild build-for-testing -scheme AutolangUI "${common[@]}" CODE_SIGNING_ALLOWED=NO | grep -E "error:|\*\* "
ui() { xcodebuild test-without-building -scheme AutolangUI "${common[@]}" -only-testing:"AutolangUITests/$1" | grep -E "error:|KEYBOARD STATUS|Test Case.*(passed|failed)|\*\* TEST"; }
ui EnableKeyboardUITests
ui KeyboardUITests
