#!/bin/bash
# 남에게 줄 zip 을 build/release 에 만든다. 커밋된 것만 넣는다. 태그·푸시·올리기는 하지 않는다.
#   tools/release.sh                       만들고 살펴보기만 한다. 다른 Mac 에서는 열리지 않는다
#   tools/release.sh --notarize PROFILE    Developer ID 로 서명하고 Apple 의 공증을 받는다.
#                                          PROFILE 은 `xcrun notarytool store-credentials` 로 넣어 둔 이름
set -euo pipefail
cd "$(dirname "$0")/.."
stop() { echo "release.sh: $*" >&2; exit 1; }
profile=''
case ${1:-} in
  '') ;;
  --notarize) profile=${2:?release.sh: 어느 프로필로?} ;;
  *) stop "$1 은 모르는 말" ;;
esac
[ -z "$(git status --porcelain)" ] || stop "커밋하지 않은 것이 있다"
out=build/release app=build/release/Tuk.app zip=build/release/Tuk-arm64.zip
rm -rf "$out"; mkdir -p "$out"
if [ -n "$profile" ]; then export SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application}"; fi
OUT=$out ./build.sh
exe=$app/Contents/MacOS/Tuk

echo "== 살펴보기"
codesign --verify --strict "$app"
[ "$(lipo -archs "$exe")" = arm64 ] || stop "이름과 달리 arm64 만이 아니다"
[ -z "$(otool -L "$exe" | tail -n +2 | grep -vE '^[[:space:]]+(/System/Library/Frameworks|/usr/lib)/')" ] || stop "Mac 에 없는 라이브러리가 필요하다"
found=$(strings -a "$exe" | grep -E "/Users/|$(id -un)|$(hostname -s)" || true)
[ -z "$found" ] || stop "실행 파일에 이 Mac 의 이름이 들어 있다: $(printf '%s\n' "$found" | head -3)"

pack() { rm -f "$zip"; ditto -c -k --norsrc --keepParent "$app" "$zip"; }
pack
if [ -n "$profile" ]; then
  echo "== 공증"
  xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait --output-format json | tee "$out/notary.json"
  [ "$(plutil -extract status raw "$out/notary.json")" = Accepted ] || stop "거절됨: xcrun notarytool log $(plutil -extract id raw "$out/notary.json") --keychain-profile $profile"
  xcrun stapler staple -q "$app"
  xcrun stapler validate "$app"
  spctl --assess --type execute --verbose=2 "$app"
  pack
fi
(cd "$out" && shasum -a 256 Tuk-arm64.zip | tee Tuk-arm64.zip.sha256)
du -h "$zip"
v=$(cat VERSION)
[ -n "$profile" ] || echo "공증하지 않았다. 나눠 주려면: tools/release.sh --notarize PROFILE"
[ -z "$profile" ] || echo "남은 일: gh release create v$v --target $(git rev-parse HEAD) $zip $zip.sha256"
