#!/bin/sh
# build/Tuk.app 을 만든다. OUT 으로 다른 자리를 준다.
# 서명: SIGN_IDENTITY, 없으면 "Apple Development" 인증서, 그것도 없으면 임시 서명.
# 같은 인증서로 서명해야 다시 빌드해도 macOS 권한이 유지된다.
set -eu
cd "$(dirname "$0")"
swift build -c release
APP=${OUT:-build}/Tuk.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Tuk "$APP/Contents/MacOS/Tuk"
strip -S -x "$APP/Contents/MacOS/Tuk"
cp -R Fonts resources/Tuk.icns LICENSE THIRD_PARTY.txt "$APP/Contents/Resources/"
version=$(cat VERSION)
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.midagedev.tuk</string>
<key>CFBundleName</key><string>Tuk</string>
<key>CFBundleExecutable</key><string>Tuk</string>
<key>CFBundleIconFile</key><string>Tuk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleDevelopmentRegion</key><string>ko</string>
<key>CFBundleAllowMixedLocalizations</key><true/>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>브라우저 탭으로 바로 가고, 잠자기와 다크 모드 명령을 System Events 에 부탁합니다.</string>
</dict></plist>
P
sign=${SIGN_IDENTITY:-}
if [ -z "$sign" ]; then
  if security find-identity -v -p codesigning | grep -q "Apple Development"; then sign="Apple Development"; else sign=-; fi
fi
stamp=--timestamp=none
case $sign in "Developer ID"*) stamp=--timestamp ;; esac
codesign --force --options runtime $stamp --entitlements resources/Tuk.entitlements --sign "$sign" "$APP"
echo "$APP"
