#!/bin/sh
# build/Tuk.app 을 만든다. 같은 인증서로 서명해야 다시 빌드해도 macOS 권한이 유지된다.
set -eu
cd "$(dirname "$0")"
swift build -c release
APP=build/Tuk.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Tuk "$APP/Contents/MacOS/Tuk"
mkdir -p "$APP/Contents/Resources"
cp -R Fonts "$APP/Contents/Resources/Fonts"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.midagedev.tuk</string>
<key>CFBundleName</key><string>Tuk</string>
<key>CFBundleExecutable</key><string>Tuk</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>ko</string>
<key>CFBundleAllowMixedLocalizations</key><true/>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSAppleEventsUsageDescription</key><string>브라우저 탭을 찾아 그 탭으로 바로 갑니다.</string>
</dict></plist>
P
codesign --force --sign "${SIGN_IDENTITY:-Apple Development}" "$APP"
echo "$APP"
