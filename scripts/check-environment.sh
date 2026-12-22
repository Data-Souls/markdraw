#!/usr/bin/env bash
set -uo pipefail

require_device=false
verbose=false

usage() {
  printf "Usage: %s [--require-device] [--verbose]\n" "$0"
}

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --require-device)
      require_device=true
      ;;
    --verbose)
      verbose=true
      ;;
    --help)
      usage
      exit 0
      ;;
    *)
      printf "Unknown argument: %s\n" "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

failures=0

pass() {
  printf "PASS  %s\n" "$1"
}

sanitize_probe_output() {
  printf "%s\n" "$1" |
    LC_ALL=C sed -E \
      -e 's#/Users/[^/[:space:]]+#/Users/<user>#g' \
      -e 's/[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}/<email>/g' \
      -e 's/[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}/<identifier>/g' \
      -e 's/[[:xdigit:]]{40}/<fingerprint>/g' \
      -e 's/([Aa][Uu][Tt][Hh][Oo][Rr][Ii][Zz][Aa][Tt][Ii][Oo][Nn]|[Tt][Oo][Kk][Ee][Nn]|[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]|[Ss][Ee][Cc][Rr][Ee][Tt])[=:][[:space:]]*[^[:space:]]+/\1=<redacted>/g' |
    awk 'NR <= 12 { printf "      %s\n", substr($0, 1, 240) } NR == 13 { print "      ..." }'
}

probe_failure_detail() {
  local command_name="$1"
  local status="$2"
  local output="$3"
  local expectation="$4"

  if [[ "$status" -ne 0 ]]; then
    printf "%s exited with status %s.\n%s" "$command_name" "$status" "$output"
  else
    printf "%s completed but did not report %s." "$command_name" "$expectation"
  fi
}

fail() {
  local label="$1"
  local detail="${2:-}"

  printf "FAIL  %s\n" "$label"
  if [[ "$verbose" == true && -n "$detail" ]]; then
    sanitize_probe_output "$detail"
  fi
  failures=$((failures + 1))
}

xcode_version="$(xcodebuild -version 2>&1)"
xcode_version_status=$?
if [[ "$xcode_version_status" -eq 0 ]] && grep -q "^Xcode 27\\.3$" <<<"$xcode_version"; then
  pass "Xcode 27.3"
else
  fail "Xcode 27.3" "$(probe_failure_detail "xcodebuild -version" "$xcode_version_status" "$xcode_version" "Xcode 27.3")"
fi

developer_directory="$(xcode-select -p 2>&1)"
developer_directory_status=$?
if [[ "$developer_directory_status" -eq 0 && "$developer_directory" == */Xcode.app/Contents/Developer ]]; then
  pass "Active Xcode developer directory"
else
  fail "Active Xcode developer directory" "$(probe_failure_detail "xcode-select -p" "$developer_directory_status" "$developer_directory" "a full Xcode developer directory")"
fi

first_launch_output="$(xcodebuild -checkFirstLaunchStatus 2>&1)"
first_launch_status=$?
if [[ "$first_launch_status" -eq 0 ]]; then
  pass "Xcode first-launch components"
else
  fail "Xcode first-launch components" "$(probe_failure_detail "xcodebuild -checkFirstLaunchStatus" "$first_launch_status" "$first_launch_output" "completed first-launch setup")"
fi

sdk_summary="$(xcodebuild -showsdks 2>&1)"
sdk_status=$?
if [[ "$sdk_status" -eq 0 ]] && grep -q "iphoneos27\\.3" <<<"$sdk_summary"; then
  pass "iOS 27.3 SDK"
else
  fail "iOS 27.3 SDK" "$(probe_failure_detail "xcodebuild -showsdks" "$sdk_status" "$sdk_summary" "the iOS 27.3 SDK")"
fi

runtime_summary="$(xcrun simctl list runtimes available 2>&1)"
runtime_status=$?
if [[ "$runtime_status" -eq 0 ]] && grep -q "com\\.apple\\.CoreSimulator\\.SimRuntime\\.iOS-26-5" <<<"$runtime_summary"; then
  pass "iOS 26.5 simulator runtime"
else
  fail "iOS 26.5 simulator runtime" "$(probe_failure_detail "xcrun simctl list runtimes available" "$runtime_status" "$runtime_summary" "the iOS 26.5 runtime")"
fi

simulator_summary="$(xcrun simctl list devices available 2>&1)"
simulator_status=$?
if [[ "$simulator_status" -eq 0 ]] && awk '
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
  fail "iPad Pro 13-inch (M5) simulator on iOS 26.5" "$(probe_failure_detail "xcrun simctl list devices available" "$simulator_status" "$simulator_summary" "the pinned iPad simulator")"
fi

if command -v xcodegen >/dev/null 2>&1; then
  pass "XcodeGen"
else
  fail "XcodeGen" "The xcodegen executable is not available on PATH."
fi

if [[ "$require_device" == true ]]; then
  signing_summary="$(security find-identity -v -p codesigning 2>&1)"
  signing_status=$?
  if [[ "$signing_status" -eq 0 ]] && grep -Eq "[1-9][0-9]* valid identities found" <<<"$signing_summary"; then
    pass "Apple Development signing identity"
  else
    fail "Apple Development signing identity" "security find-identity exited with status $signing_status or found no valid signing identity. Identity details were suppressed."
  fi

  # devicectl also lists unpaired devices and simulators, and reports simulators as paired.
  paired_ipad_filter="properties.hardware.deviceType = 'iPad' AND properties.hardware.reality = 'physical' AND properties.connection.pairingState = 'paired'"
  device_summary="$(xcrun devicectl list devices --filter "$paired_ipad_filter" 2>&1)"
  device_status=$?
  if [[ "$device_status" -eq 0 ]] && grep -q "iPad" <<<"$device_summary"; then
    pass "Paired iPad"
  else
    fail "Paired iPad" "xcrun devicectl list devices exited with status $device_status or found no paired physical iPad. Device details were suppressed."
  fi
fi

if [[ "$failures" -gt 0 ]]; then
  printf "\n%d readiness check(s) failed.\n" "$failures"
  exit 1
fi

development_target="iPad Simulator"
if [[ "$require_device" == true ]]; then
  development_target="physical iPad"
fi

printf "\nEnvironment is ready for %s development.\n" "$development_target"
