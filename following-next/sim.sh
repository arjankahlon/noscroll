#!/bin/zsh
# Builds a debug copy for the iOS Simulator and launches it. Debug copies never change anything on Instagram.
# Usage: ./sim.sh [device name or id]
set -e
cd "$(dirname "$0")"
DEVICE="${1:-iPhone 17}"; APP=build/sim/Following.app
rm -rf build/sim && mkdir -p "$APP"
xcrun -sdk iphonesimulator swiftc -target arm64-apple-ios17.0-simulator -swift-version 5 -Onone -g -D DEBUG -parse-as-library -module-name Following \
  -wmo Core/*.swift App/*.swift -o "$APP/Following" 2>&1 | grep -E "error|warning: var" -A2 || true
[[ -f "$APP/Following" ]] || exit 1
cp Resources/*.js Resources/instagram.json ../ios/NoScroll/Resources/noscroll.js "$APP/"
xcrun actool Resources/Assets.xcassets --compile "$APP" --platform iphonesimulator --minimum-deployment-target 17.0 --app-icon AppIcon \
  --output-partial-info-plist build/sim/partial.plist >/dev/null
sed -n '/^<?xml/,/^<\/dict><\/plist>/p' ../following/sim.sh > "$APP/Info.plist"
/usr/libexec/PlistBuddy -c "Merge build/sim/partial.plist" "$APP/Info.plist" >/dev/null
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString 2.0" "$APP/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null
xcrun simctl install "$DEVICE" "$APP"
xcrun simctl terminate "$DEVICE" com.arjankahlon.following 2>/dev/null || true
xcrun simctl launch "$DEVICE" com.arjankahlon.following
