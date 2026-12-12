#!/usr/bin/env bash
# Autolang.app을 만듦. SIGN_IDENTITY가 없으면 ad-hoc 서명함(빌드마다 손쉬운 사용 권한을 다시 줘야 할 수 있음).
#   SIGN_IDENTITY="Apple Development: ..." ./scripts/build_app.sh
#   SIGN_IDENTITY="Developer ID Application: 이름 (팀ID)" ...: 배포용. 공증은 scripts/release.sh가 함
#   INSTALL=1 ...: /Applications/Autolang.app으로도 복사함 (로그인 시 자동 실행은 이 위치에서 켜는 것이 안전함)
# Apple 칩(arm64)만 지원함. Intel Mac에서 빌드해도 arm64 실행 파일을 만듦
set -euo pipefail
cd "$(dirname "$0")/.."
model=../models/detector.json
[ -f "$model" ] || { echo "missing $model: run scripts/train.py first" >&2; exit 1; }
# 결과 폴더는 Xcode 버전마다 다름 (.build/apple/Products/Release, .build/out/Products/Release 등): SwiftPM에게 물어봄
args=(-c release --product AutolangApp --arch arm64)
xcrun swift build "${args[@]}"
bin=$(xcrun swift build "${args[@]}" --show-bin-path)/AutolangApp
app=build/Autolang.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/Autolang"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp "$model" "$app/Contents/Resources/detector.json"
# 인증서로 서명할 때는 공증에 필요한 보안 타임스탬프를 붙임 (ad-hoc 서명은 타임스탬프를 받을 수 없음)
stamp=()
[ -n "${SIGN_IDENTITY:-}" ] && [ "$SIGN_IDENTITY" != - ] && stamp=(--timestamp)
codesign --force --options runtime ${stamp[@]+"${stamp[@]}"} --sign "${SIGN_IDENTITY:--}" "$app"
[ "$(lipo -archs "$app/Contents/MacOS/Autolang")" = arm64 ] || { echo "arm64 실행 파일이 아님" >&2; exit 1; }
./scripts/check_no_network.sh "$app/Contents/MacOS/Autolang"
echo "built $app ($(lipo -archs "$app/Contents/MacOS/Autolang"))"
if [ "${INSTALL:-}" = 1 ]; then
    rm -rf /Applications/Autolang.app
    ditto "$app" /Applications/Autolang.app
    echo "installed /Applications/Autolang.app"
fi
