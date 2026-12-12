---
name: autolang-maintain
description: Verify, PR, merge, version-bump and publish a GitHub release for the Autolang macOS menu-bar app in this repo. CI only runs the unit tests, so the rest of the checks and the release are done here. Use when changing mac/ or autolang/ code, preparing a release, restoring models/detector.json, or when the user says release, 배포, 머지, or asks how to check a change before merging.
---

# Autolang 유지보수

`.github/workflows/test.yml`이 PR과 main push에서 단위 시험만 돌림: macOS에서 `swift test`, Ubuntu에서 `python3 -I -m unittest discover -s tests -t .`.
`mac/`, `autolang/`, `tests/`가 바뀔 때만 돌아서 문서나 스킬만 바꾼 PR에는 체크가 붙지 않음. 모델과 데이터가 저장소에 없어서 그것이 필요한 시험(Swift 3개, Python 8개)은 건너뜀.
`.github/workflows/app.yml`은 `mac/`가 바뀐 PR·main push와 릴리스 게시 때 최신 릴리스 dmg에서 모델을 꺼내(릴리스 본문의 sha256 앞 12자리와 대조) arm64 앱을 빌드하고(Apple 칩 전용, Intel은 0.1.7까지), 릴리스 게시 때는 올린 dmg(체크섬, 아키텍처, 서명, 버전, 네트워크 심볼)도 검사함. 빌드한 앱은 실행 기록에 `Autolang-app` zip으로 남음.
그 밖의 검증(아래 표)과 릴리스는 이 스킬의 절차로 로컬에서 함. 머지와 배포는 사용자가 그 동사를 말했을 때만 함.

## 1. 검증 (머지 전)

CI가 못 하는 것을 로컬에서 확인함. CI가 붙는 변경이면 `gh pr checks <번호>`가 통과한 뒤 머지함.

| 무엇을 바꿨나 | 돌릴 것 |
|---|---|
| `mac/` Swift 코드 | `cd mac && /usr/bin/swift test` (CI와 같음. 푸시 전에 돌림) |
| 판정 로직 (`autolang/`, `Detector`, `Lexicon`, `Session` 판정) | 위 + `models/detector.json`을 둔 채 `python3 -I -m unittest discover -s tests -t .`(CI에서는 건너뛰는 8개까지 돌림) + README의 golden/벤치마크 절차 |
| `AutolangCore` 공유 코드 | 위 + `ios/scripts/test.sh` (xcodegen, 시뮬레이터, `models/detector.json` 필요) |
| 메뉴 등 화면 | 테스트로 못 잡음. `mac/scripts/build_app.sh`로 빌드해서 메뉴를 직접 열어 봄 |

- `swift`는 PATH의 것(swiftly 5.6.3)이 아니라 `/usr/bin/swift`를 씀. Package가 tools 5.9를 요구해서 5.6.3은 읽지 못함
- 마지막으로 확인했을 때(0.1.9, 모델을 둔 상태): Swift 123개 실패 0, Python 97개 통과. 이 PC에는 `xcodegen`이 없어서 iOS 시험은 못 돌림

## 2. PR과 머지

1. 브랜치 `t3/<이름>`으로 push하고 `gh pr create --base main`. 체크가 붙었으면 `gh pr checks <번호> --watch`로 결과를 확인함. 커밋과 PR에 Co-authored-by를 붙이지 않음
2. 머지는 `gh pr merge <번호> --rebase` (머지 커밋을 만들지 않음). 브랜치는 지우지 않음
3. 다른 PR 위에 쌓은 PR은 아래 PR을 rebase 머지하면 커밋 해시가 달라져 충돌로 표시됨. 남은 커밋을 `main` 위로 옮긴 새 브랜치로 PR을 다시 열고(강제 푸시하지 않음) 예전 PR은 닫음. 예전 브랜치 끝과 `git diff`가 비는지 확인함 (#15·#16·#17 → #19)

## 3. 릴리스

버전은 기능 PR과 따로 "Release x.y.z with release notes" PR로 올림.

1. `mac/Resources/Info.plist`의 `CFBundleShortVersionString`(버전)과 `CFBundleVersion`(빌드, +1)을 올림
2. `mac/release-notes/<버전>.md` 작성. 직전 노트(`0.1.4.md` 등)의 틀을 따름: 변경 사항 / 달라지지 않는 것 / 알려진 한계 / 업그레이드. 확인하지 않은 것은 쓰지 않음
3. PR을 머지한 뒤 `git fetch origin && git switch --detach origin/main`. `release.sh`는 HEAD가 `origin/main`에 있고 작업 트리가 깨끗해야(추적하지 않는 파일 포함) 동작함
4. `models/detector.json`이 있는지 확인 (아래 4번)
5. `cd mac && PUBLISH=1 ./scripts/release.sh`. 먼저 `DRAFT=1`로 올려 보면 공개 전에 확인할 수 있음. 같은 버전의 초안은 `REPLACE_DRAFT=1`로 다시 만듦
6. 확인: `gh release view v<버전> --json isDraft,targetCommitish,assets`에서 초안이 아니고, target이 `git rev-parse origin/main`과 같고, arm64 dmg 1개와 `SHA256SUMS.txt`가 있어야 함

서명: 키체인에 Developer ID 인증서와 `notarytool` 프로필(`autolang`)이 있으면 `SIGN_IDENTITY`, `NOTARY_PROFILE`을 줘서 공증함 (`security find-identity -v -p codesigning`). 없으면 ad-hoc 서명 빌드가 되고, 릴리스 본문이 `xattr` 안내를 붙여 줌. 마지막으로 확인했을 때는 Apple Development 인증서만 있었음

## 4. models/detector.json이 없을 때

`models/`는 gitignore 대상이고 로컬 학습 산출물임. 재학습하면 같은 모델이 나오지 않으므로(README 참고) 직전 릴리스의 모델을 꺼내 씀. 판정 모델을 바꾸는 변경이면 쓰지 말고 `scripts/train.py`로 학습해서 벤치마크로 확인함. 사전 규칙(목록, 상수)만 바꾼 변경이면 직전 릴리스 모델에 `scripts/rebuild_lexicon.py`로 사전만 다시 만들어 얹음. `train.py`는 Homebrew 데이터가 바뀌어 트리와 언어 모델까지 달라지기 때문임(0.1.8 모델이 이렇게 만들어짐).

1. 받은 파일은 새 빈 디렉터리에 둠: `gh release download v<직전 버전> -p '*arm64.dmg' -D <새 임시 디렉터리>`
   - 2026-12-12에 저장소를 커밋 1개로 새로 시작해서 v0.1.6 이전 릴리스는 비공개 보관 저장소에만 있음: `-R zereight/autolang-switch-history`
2. `hdiutil attach <dmg> -mountpoint <임시>/mnt -nobrowse -readonly`
3. `mkdir -p models && cp <임시>/mnt/Autolang.app/Contents/Resources/detector.json models/`, 그다음 `hdiutil detach`
4. `shasum -a 256 models/detector.json`의 앞 12자리를 직전 릴리스 본문의 "모델 detector.json sha256 앞 12자리"와 대조함. 다르면 쓰지 않음
