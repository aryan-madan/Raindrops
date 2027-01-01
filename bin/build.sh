#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
npm run build
sh bin/cloudflared.sh
swift build --package-path app
if [ ! -f app/Raindrops.app/Contents/Info.plist ]; then
  mkdir -p app/Raindrops.app/Contents/Resources
  cat > app/Raindrops.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>Raindrops</string>
    <key>CFBundleIconFile</key><string>logo</string>
    <key>CFBundleIconName</key><string>logo</string>
    <key>CFBundleIdentifier</key><string>com.aryan.raindrops</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Raindrops</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
fi
mkdir -p app/Raindrops.app/Contents/MacOS
mkdir -p app/Raindrops.app/Contents/Resources/Raindrops_Raindrops.bundle
cp app/.build/out/Products/Debug/Raindrops app/Raindrops.app/Contents/MacOS/Raindrops
cp -R app/.build/out/Products/Debug/Raindrops_Raindrops.bundle/. app/Raindrops.app/Contents/Resources/Raindrops_Raindrops.bundle/
icon_out=$(mktemp -d)
xcrun actool "$root/logo.icon" --compile "$icon_out" --platform macosx --minimum-deployment-target 26.0 --app-icon logo --output-partial-info-plist "$icon_out/icon-info.plist" > /dev/null
cp "$icon_out/Assets.car" "$icon_out/logo.icns" app/Raindrops.app/Contents/Resources/
rm -rf "$icon_out"
plist=app/Raindrops.app/Contents/Info.plist
plutil -replace CFBundleIconName -string logo "$plist"
plutil -replace CFBundleIconFile -string logo "$plist"
touch app/Raindrops.app
open app/Raindrops.app
