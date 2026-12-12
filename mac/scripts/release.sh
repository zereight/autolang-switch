#!/usr/bin/env bash
# 배포용 Autolang.app을 아키텍처별 dmg(Apple Silicon용 arm64, Intel용 x86_64)로 만듦.
# dmg를 열면 Autolang.app과 Applications 바로가기가 보여서 끌어다 놓으면 설치됨.
#   ./scripts/release.sh            # mac/dist/Autolang-<버전>-<arch>.dmg 와 SHA256SUMS.txt만 만듦 (올리지 않음)
#   PUBLISH=1 ./scripts/release.sh  # 위에 더해 GitHub Release v<버전>을 만들고 dmg를 붙임 (gh 필요)
#   DRAFT=1 PUBLISH=1 ...           # 초안으로 올림. GitHub에서 확인한 뒤 직접 공개함
#   REPLACE_DRAFT=1 PUBLISH=1 ...   # 같은 버전의 초안이 이미 있으면 지우고 다시 만듦 (공개된 릴리스는 건드리지 않음)
#   SIGN_IDENTITY="Developer ID Application: 이름 (팀ID)" NOTARY_PROFILE=autolang ./scripts/release.sh
#                                   # Developer ID로 서명하고 Apple 공증을 받아 앱과 dmg에 붙임(staple). 받는 사람이 xattr 없이 열 수 있음.
#                                   # NOTARY_PROFILE은 xcrun notarytool store-credentials로 키체인에 저장한 이름임
# 버전은 Resources/Info.plist의 CFBundleShortVersionString을 따름. 올리기 전에 이 값을 먼저 올릴 것.
# 한 번 universal로 빌드한 뒤 lipo -thin으로 나누므로 두 dmg의 코드는 같고, 나눈 뒤 다시 서명함.
# 모델(models/detector.json)은 로컬에서 학습한 것을 그대로 넣음. 데이터가 매일 바뀌는 Homebrew API를 쓰므로
# CI에서 새로 학습하지 않고, 벤치마크로 확인한 모델을 올리려고 로컬 빌드로 둠.
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
tag=v$version
archs=(arm64 x86_64)
replace_draft=0

# 서명 방식: ad-hoc(-), 인증서, 인증서 + 공증
identity=${SIGN_IDENTITY:--}
stamp=()
[ "$identity" != - ] && stamp=(--timestamp)
notarize=0
if [ -n "${NOTARY_PROFILE:-}" ]; then
    [[ "$identity" == "Developer ID Application:"* ]] || { echo "공증하려면 SIGN_IDENTITY가 Developer ID Application 인증서여야 함" >&2; exit 1; }
    notarize=1
elif [[ "$identity" == "Developer ID Application:"* ]]; then
    echo "Developer ID로 서명하면서 공증하지 않으면 다른 Mac의 Gatekeeper가 막음. NOTARY_PROFILE을 줄 것" >&2
    exit 1
fi

# 공증을 받고 결과(ticket)를 붙임. 실패하면 Apple이 준 기록을 보여 주고 멈춤
notarize() {
    local file=$1 submit=$1 out id
    if [ -d "$file" ]; then  # .app은 zip으로 묶어서 냄
        submit=$file.zip
        ditto -c -k --keepParent "$file" "$submit"
    fi
    out=$(xcrun notarytool submit "$submit" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)
    [ "$submit" != "$file" ] && rm -f "$submit"
    if [ "$(echo "$out" | /usr/bin/python3 -I -c 'import json,sys; print(json.load(sys.stdin)["status"])')" != Accepted ]; then
        id=$(echo "$out" | /usr/bin/python3 -I -c 'import json,sys; print(json.load(sys.stdin)["id"])')
        xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
        echo "공증 실패: $file" >&2
        exit 1
    fi
    xcrun stapler staple "$file"
    xcrun stapler validate "$file"
}

# 중간에 실패해도 마운트된 dmg를 남기지 않음
cleanup() {
    for m in dist/mnt-*; do
        [ -d "$m" ] || continue
        hdiutil detach -quiet "$m" >/dev/null 2>&1 || hdiutil detach -quiet -force "$m" >/dev/null 2>&1 || true
    done
}
trap cleanup EXIT

if [ "${PUBLISH:-}" = 1 ]; then
    command -v gh >/dev/null || { echo "gh가 필요함" >&2; exit 1; }
    [ -z "$(git status --porcelain)" ] || { echo "커밋하지 않은 변경이 있음. 먼저 커밋하고 push할 것" >&2; exit 1; }
    git fetch --quiet origin
    git merge-base --is-ancestor HEAD origin/main || { echo "HEAD가 origin/main에 없음. 먼저 push할 것" >&2; exit 1; }
    if gh release view "$tag" >/dev/null 2>&1; then
        if [ "${REPLACE_DRAFT:-}" = 1 ] && [ "$(gh release view "$tag" --json isDraft --jq .isDraft)" = true ]; then
            replace_draft=1
        else
            echo "$tag 릴리스가 이미 있음. Info.plist 버전을 올리거나, 초안이면 REPLACE_DRAFT=1을 붙일 것" >&2
            exit 1
        fi
    fi
fi

UNIVERSAL=1 ./scripts/build_app.sh

rm -rf dist
mkdir -p dist
for arch in "${archs[@]}"; do
    root=dist/dmg-$arch   # dmg에 담을 내용: Autolang.app, Applications 바로가기, 볼륨 아이콘
    mnt=dist/mnt-$arch
    tmp=dist/tmp-$arch.dmg
    dmg=dist/Autolang-$version-$arch.dmg
    mkdir -p "$root"

    # 확장 속성을 빼고 복사해야 ._ 찌꺼기 파일이 안 생김
    ditto --norsrc --noextattr --noqtn --noacl build/Autolang.app "$root/Autolang.app"
    bin=$root/Autolang.app/Contents/MacOS/Autolang
    lipo "$bin" -thin "$arch" -output "$bin.thin"
    mv "$bin.thin" "$bin"
    chmod 755 "$bin"
    [ "$(lipo -archs "$bin")" = "$arch" ] || { echo "$arch 실행 파일이 아님" >&2; exit 1; }
    codesign --force --options runtime ${stamp[@]+"${stamp[@]}"} --sign "$identity" "$root/Autolang.app"
    codesign --verify --deep --strict "$root/Autolang.app"
    ./scripts/check_no_network.sh "$bin"
    # 앱에도 공증 결과를 붙여 둠: dmg 밖으로 복사한 앱을 인터넷 없이 처음 열어도 Gatekeeper가 통과시킴
    [ "$notarize" = 1 ] && notarize "$root/Autolang.app"
    ln -s /Applications "$root/Applications"
    cp Resources/AppIcon.icns "$root/.VolumeIcon.icns"
    # 변경 기록을 끄는 표시(no_log)를 처음 마운트하기 전부터 넣어 둠. 마운트한 뒤에 지우고 다시 만들면
    # fseventsd가 그 사이에 폴더를 먼저 만들거나 UUID 파일을 써서 실패함
    mkdir -p "$root/.fseventsd"
    touch "$root/.fseventsd/no_log"

    # 쓰기 가능한 이미지로 만들어 볼륨 아이콘을 켜고 Spotlight 흔적을 지운 뒤 압축본으로 바꿈
    hdiutil create -quiet -volname Autolang -srcfolder "$root" -fs HFS+ -format UDRW -ov "$tmp"
    mkdir -p "$mnt"
    hdiutil attach -quiet "$tmp" -mountpoint "$mnt" -nobrowse -noautoopen -readwrite
    xcrun SetFile -a C "$mnt"
    # Spotlight 흔적을 지우고, .fseventsd에는 no_log만 남김 (지우고 다시 만들지 않음)
    rm -rf "$mnt/.Spotlight-V100" "$mnt/.Trashes"
    mkdir -p "$mnt/.fseventsd"
    find "$mnt/.fseventsd" -mindepth 1 ! -name no_log -exec rm -rf {} +
    touch "$mnt/.fseventsd/no_log"
    sync
    # fseventsd가 no_log와 상관없이 볼륨 UUID 파일을 늦게 쓸 때가 있음 (변경 기록이 아니라 임의 UUID 하나). 분리 직전에 지움
    rm -f "$mnt/.fseventsd/fseventsd-uuid"
    hdiutil detach -quiet "$mnt" || hdiutil detach -quiet -force "$mnt"
    hdiutil convert -quiet "$tmp" -format UDZO -imagekey zlib-level=9 -ov -o "$dmg"
    rm -rf "$tmp" "$root"
    if [ "$identity" != - ]; then
        codesign --force ${stamp[@]+"${stamp[@]}"} --sign "$identity" "$dmg"
    fi
    [ "$notarize" = 1 ] && notarize "$dmg"

    # 만든 dmg를 읽기 전용으로 열어서 내용 검사: 예상한 파일만 있고, 실행 파일이 이 아키텍처 하나이고, 서명이 유효함
    hdiutil verify -quiet "$dmg"
    hdiutil attach -quiet "$dmg" -mountpoint "$mnt" -nobrowse -noautoopen -readonly
    listing=$(ls -A "$mnt" | LC_ALL=C sort | tr '\n' ' ')
    [ "$listing" = ".VolumeIcon.icns .fseventsd Applications Autolang.app " ] || { echo "$dmg 내용이 예상과 다름: $listing" >&2; exit 1; }
    fsev=$(ls -A "$mnt/.fseventsd" | LC_ALL=C sort | tr '\n' ' ')
    [ "$fsev" = "no_log " ] || [ "$fsev" = "fseventsd-uuid no_log " ] || { echo "${dmg}의 .fseventsd에 기록이 남아 있음: $fsev" >&2; exit 1; }
    [ "$(lipo -archs "$mnt/Autolang.app/Contents/MacOS/Autolang")" = "$arch" ] || { echo "${dmg}의 실행 파일이 ${arch}가 아님" >&2; exit 1; }
    codesign --verify --deep --strict "$mnt/Autolang.app"
    if [ "$notarize" = 1 ]; then
        spctl -a -vv -t exec "$mnt/Autolang.app" 2>&1 | grep -q "source=Notarized Developer ID" || { echo "${dmg} 안의 앱이 공증된 것으로 보이지 않음" >&2; exit 1; }
    fi
    junk=$(find "$mnt" -name '._*' -o -name '.DS_Store' -o -name '__MACOSX' | head -3)
    [ -z "$junk" ] || { echo "${dmg}에 찌꺼기 파일이 들어 있음: $junk" >&2; exit 1; }
    hdiutil detach -quiet "$mnt"
    rmdir "$mnt"
done
(cd dist && shasum -a 256 Autolang-"$version"-*.dmg > SHA256SUMS.txt)
model_sha=$(shasum -a 256 ../models/detector.json | cut -c1-12)
arm_sha=$(grep -- "-arm64.dmg" dist/SHA256SUMS.txt | cut -d' ' -f1)
x86_sha=$(grep -- "-x86_64.dmg" dist/SHA256SUMS.txt | cut -d' ' -f1)

{
    # 이번 버전의 변경 사항 (mac/release-notes/<버전>.md)이 있으면 맨 위에 붙임
    if [ -f "release-notes/$version.md" ]; then cat "release-notes/$version.md"; fi
    cat <<EOF
## 설치
1. 내 Mac에 맞는 dmg를 받음. Apple 메뉴 > 이 Mac에 관하여에서 칩이 Apple M1 같은 Apple 칩이면 arm64, 프로세서가 Intel이면 x86_64임
   - Apple Silicon (M1 이후): \`Autolang-$version-arm64.dmg\`
   - Intel: \`Autolang-$version-x86_64.dmg\`
2. dmg를 열고 \`Autolang.app\`을 \`Applications\` 폴더로 끌어다 놓음
$(if [ "$notarize" = 1 ]; then
    echo "3. Apple 공증을 받은 빌드라서 처음 열 때 \"인터넷에서 받은 앱\" 확인 창만 뜸. 열기를 누름"
else
    printf '%s\n' '3. 처음 열 때 "확인할 수 없는 개발자" 경고로 막히면 터미널에서 아래를 실행한 뒤 다시 엶.' \
        '   Apple 개발자 서명과 공증이 없는 빌드라서 그럼' \
        '   ```' '   xattr -dr com.apple.quarantine /Applications/Autolang.app' '   ```'
fi)
4. 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 Autolang을 켬

macOS 13 이상. 다른 한영 자동 전환 앱과 같이 켜면 안 됨.
네트워크를 쓰지 않음 (빌드할 때 실행 파일의 네트워크 심볼을 검사함).

## 데이터 출처
판정 모델은 아래 데이터로 학습함.
- hermitdave/FrequencyWords (OpenSubtitles 2018, CC-BY-SA-4.0)
- e9t/nsmc (CC0)
- Homebrew formula/cask API (BSD-2-Clause), GitHub Linguist (MIT)

## 검증
\`shasum -a 256 -c SHA256SUMS.txt\`로 확인함.
- \`Autolang-$version-arm64.dmg\`: \`$arm_sha\`
- \`Autolang-$version-x86_64.dmg\`: \`$x86_sha\`
- 모델 \`detector.json\` sha256 앞 12자리: \`$model_sha\`
EOF
} > dist/notes.md

for arch in "${archs[@]}"; do
    echo "dist/Autolang-$version-$arch.dmg ($(du -h "dist/Autolang-$version-$arch.dmg" | cut -f1))"
done

if [ "${PUBLISH:-}" = 1 ]; then
    [ "$replace_draft" = 1 ] && gh release delete "$tag" --yes
    args=(--target "$(git rev-parse HEAD)" --title "Autolang $version" --notes-file dist/notes.md)
    [ "${DRAFT:-}" = 1 ] && args+=(--draft)
    gh release create "$tag" dist/Autolang-"$version"-*.dmg dist/SHA256SUMS.txt "${args[@]}"
fi
