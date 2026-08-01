#!/usr/bin/env bash
set -uo pipefail

require_device=false
if [[ "${1:-}" == "--require-device" ]]; then
  require_device=true
fi

failures=0

pass() {
  printf "PASS  %s\n" "$1"
}

fail() {
  printf "FAIL  %s\n" "$1"
  failures=$((failures + 1))
}

xcode_version="$(xcodebuild -version 2>/dev/null)"
if grep -q "^Xcode 26\\.6$" <<<"$xcode_version"; then
  pass "Xcode 26.6"
else
  fail "Xcode 26.6"
fi

developer_directory="$(xcode-select -p 2>/dev/null)"
if [[ "$developer_directory" == */Xcode.app/Contents/Developer ]]; then
  pass "Active Xcode developer directory"
else
  fail "Active Xcode developer directory"
fi

if xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
  pass "Xcode first-launch components"
else
  fail "Xcode first-launch components"
fi

if xcodebuild -showsdks 2>/dev/null | grep -q "iphoneos26\\.5"; then
  pass "iOS 26.5 SDK"
else
  fail "iOS 26.5 SDK"
fi

runtime_summary="$(xcrun simctl list runtimes available 2>/dev/null)"
if grep -q "com\\.apple\\.CoreSimulator\\.SimRuntime\\.iOS-26-5" <<<"$runtime_summary"; then
  pass "iOS 26.5 simulator runtime"
else
  fail "iOS 26.5 simulator runtime"
fi

simulator_summary="$(xcrun simctl list devices available 2>/dev/null)"
if awk '
  /^-- iOS 26\.5 --$/ {
    in_runtime = 1
    next
  }
  /^-- / {
    in_runtime = 0
  }
  in_runtime && /^[[:space:]]+iPad Pro 13-inch \(M5\) \(/ {
    found = 1
  }
  END {
    exit(found ? 0 : 1)
  }
' <<<"$simulator_summary"; then
  pass "iPad Pro 13-inch (M5) simulator on iOS 26.5"
else
  fail "iPad Pro 13-inch (M5) simulator on iOS 26.5"
fi

if command -v xcodegen >/dev/null 2>&1; then
  pass "XcodeGen"
else
  fail "XcodeGen"
fi

if [[ "$require_device" == true ]]; then
  signing_summary="$(security find-identity -v -p codesigning 2>/dev/null)"
  if grep -Eq "[1-9][0-9]* valid identities found" <<<"$signing_summary"; then
    pass "Apple Development signing identity"
  else
    fail "Apple Development signing identity"
  fi

  device_summary="$(xcrun devicectl list devices 2>/dev/null)"
  if grep -q "iPad" <<<"$device_summary"; then
    pass "Paired iPad"
  else
    fail "Paired iPad"
  fi
fi

if [[ "$failures" -gt 0 ]]; then
  printf "\n%d readiness check(s) failed.\n" "$failures"
  exit 1
fi

printf "\nEnvironment is ready for %s development.\n" "$([[ "$require_device" == true ]] && printf "physical iPad" || printf "iPad Simulator")"
