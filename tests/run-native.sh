#!/bin/sh
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TEST_BINARY=$(mktemp "${TMPDIR:-/tmp}/campus-native-tests.XXXXXX")
CAPTCHA_BINARY=$(mktemp "${TMPDIR:-/tmp}/campus-native-captcha.XXXXXX")
BRIDGE_BINARY=$(mktemp "${TMPDIR:-/tmp}/campus-native-bridge.XXXXXX")
BRIDGE_TEST_BINARY=$(mktemp "${TMPDIR:-/tmp}/campus-native-bridge-test.XXXXXX")
trap 'rm -f "$TEST_BINARY" "$CAPTCHA_BINARY" "$BRIDGE_BINARY" "$BRIDGE_TEST_BINARY"' EXIT HUP INT TERM

NATIVE="$ROOT/desktop/native"
UI="$ROOT/desktop/ui"

xcrun swiftc -parse-as-library -target arm64-apple-macosx13.5 \
  "$NATIVE/CampusHistory.swift" \
  "$NATIVE/Models.swift" \
  "$NATIVE/Diagnostics.swift" \
  "$NATIVE/SchoolHTTP.swift" \
  "$NATIVE/SchoolHTML.swift" \
  "$NATIVE/SchoolClient.swift" \
  "$NATIVE/Electricity.swift" \
  "$NATIVE/LocalSettings.swift" \
  "$NATIVE/CardFallback.swift" \
  "$NATIVE/DashboardCache.swift" \
  "$NATIVE/NativeDashboard.swift" \
  "$NATIVE/WidgetAgents.swift" \
  "$UI/PurposeAnalysis.swift" \
  "$ROOT/tests/native/main.swift" \
  -o "$TEST_BINARY"
"$TEST_BINARY"

xcrun swiftc -parse-as-library -target arm64-apple-macosx13.5 \
  "$NATIVE/CampusHistory.swift" \
  "$NATIVE/Models.swift" \
  "$NATIVE/Diagnostics.swift" \
  "$NATIVE/SchoolHTTP.swift" \
  "$NATIVE/SchoolHTML.swift" \
  "$NATIVE/SchoolClient.swift" \
  "$ROOT/tests/native/captcha.swift" \
  -o "$CAPTCHA_BINARY"
"$CAPTCHA_BINARY"

xcrun swiftc -parse-as-library -target arm64-apple-macosx13.5 \
  "$NATIVE/WidgetBridge.swift" \
  -o "$BRIDGE_BINARY"

xcrun swiftc -parse-as-library -target arm64-apple-macosx13.5 \
  "$ROOT/tests/native/bridge.swift" \
  -o "$BRIDGE_TEST_BINARY"
"$BRIDGE_TEST_BINARY" "$BRIDGE_BINARY"
