#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
VERSION=${APP_VERSION:-$(cat "$ROOT/VERSION")}
OUTPUT=${1:-"$ROOT/../校园余额-v$VERSION.app"}
if ! printf '%s' "$VERSION" | grep -Eq '^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$'; then echo 'Invalid APP_VERSION' >&2; exit 1; fi
BUILD_VERSION=$(printf '%s' "$VERSION" | awk -F. '{print ($1 * 1000000) + ($2 * 1000) + $3}')
SPARKLE_DIR=$(sh "$ROOT/desktop/prepare-sparkle.sh")
if [ -e "$OUTPUT" ]; then echo "Output already exists: $OUTPUT" >&2; exit 1; fi
mkdir -p "$OUTPUT/Contents/MacOS" "$OUTPUT/Contents/Resources" "$OUTPUT/Contents/Frameworks"
cp "$ROOT/desktop/Info.plist" "$OUTPUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$OUTPUT/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_VERSION" "$OUTPUT/Contents/Info.plist"
cp -R "$SPARKLE_DIR/Sparkle.framework" "$OUTPUT/Contents/Frameworks/"
ICON_DIR=$(mktemp -d "${TMPDIR:-/tmp}/campus-icon.XXXXXXXX")
trap 'rm -rf "$ICON_DIR"' EXIT HUP INT TERM
swift "$ROOT/desktop/make-icon.swift" "$ROOT/desktop/assets/campus-balance-icon.svg" "$ICON_DIR/AppIcon.iconset"
iconutil -c icns "$ICON_DIR/AppIcon.iconset" -o "$OUTPUT/Contents/Resources/AppIcon.icns"

NATIVE="$ROOT/desktop/native"
UI="$ROOT/desktop/ui"
SHARED_CORE="
$NATIVE/CampusHistory.swift
$NATIVE/Models.swift
$NATIVE/Diagnostics.swift
$NATIVE/SchoolHTTP.swift
$NATIVE/SchoolHTML.swift
$NATIVE/SchoolClient.swift
$NATIVE/Electricity.swift
$NATIVE/LocalSettings.swift
$NATIVE/CardFallback.swift
$NATIVE/DashboardCache.swift
$NATIVE/NativeDashboard.swift
$NATIVE/WidgetSnapshots.swift
"

# Background widget refresh worker
# shellcheck disable=SC2086
swiftc -O -parse-as-library -target arm64-apple-macosx13.5 \
  $SHARED_CORE \
  "$NATIVE/WidgetRefresh.swift" \
  -o "$OUTPUT/Contents/Resources/CampusWidgetRefresh"

# Pure SwiftUI + AppKit main app (no local HTTP server subprocess, no Node/Electron)
# shellcheck disable=SC2086
swiftc -O -parse-as-library -target arm64-apple-macosx13.5 \
  -F "$OUTPUT/Contents/Frameworks" \
  -framework Sparkle -framework AppKit -framework SwiftUI -framework WebKit \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  $SHARED_CORE \
  "$NATIVE/WidgetAgents.swift" \
  "$UI/Theme.swift" \
  "$UI/PurposeAnalysis.swift" \
  "$UI/AppStore.swift" \
  "$UI/LoginView.swift" \
  "$UI/TrendChartView.swift" \
  "$UI/SettingsSheet.swift" \
  "$UI/DashboardView.swift" \
  "$ROOT/desktop/main.swift" \
  -o "$OUTPUT/Contents/MacOS/CampusBalance"

codesign --force --deep --sign - "$OUTPUT" >/dev/null
echo "Built: $OUTPUT"
