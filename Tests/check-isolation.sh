#!/bin/bash
set -euo pipefail
runtime="$(xcrun simctl list runtimes -j | jq -er '[.runtimes[] | select(.isAvailable and (.identifier | contains(".iOS-")))] | sort_by(.version | split(".") | map(tonumber)) | last.identifier // empty')"
device="$(xcrun simctl create SHUIsolation com.apple.CoreSimulator.SimDeviceType.iPhone-16-Plus "$runtime")"
trap 'xcrun simctl delete "$device"' EXIT
xcrun simctl boot "$device"
command -v xcodegen || brew install xcodegen
mkdir -p build
# Build in a disposable copy so the probe never enters the IPA.
cp -R App Core Tests project.yml build/
cd build
echo >> App/SchoolApp.swift
cat Tests/IsolationProbe.swift >> App/SchoolApp.swift
xcodegen generate
xcodebuild -quiet -project SHUTimetable.xcodeproj -scheme SHUTimetable -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath Simulator \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG ISOLATION_TESTS" build
xcrun simctl bootstatus "$device"
app=Simulator/Build/Products/Debug-iphonesimulator/SHUTimetable.app
base=tw.mrhaibaoseal.shutimetable
install_fixture() {
  local id="$1" version="$2"
  plutil -replace CFBundleIdentifier -string "$id" "$app/Info.plist"
  plutil -replace CFBundleVersion -string "$version" "$app/Info.plist"
  codesign --force --sign - --identifier "$id" "$app"
  codesign --verify "$app"
  xcrun simctl install "$device" "$app"
}
sandbox() { xcrun simctl get_app_container "$device" "$1" data; }
database() { echo "$(sandbox "$1")/Library/Application Support/shutimetable.store"; }
probe() {
  local id="$1" action="$2" value="$3" result
  result="$(sandbox "$id")/tmp/probe-$action"
  test ! -e "$result"
  SIMCTL_CHILD_SHU_PROBE="$action" SIMCTL_CHILD_SHU_VALUE="$value" xcrun simctl launch "$device" "$id"
  for n in {1..60}; do
    if [[ -f "$result" ]]; then break; fi
    sleep 1
  done
  if [[ ! -f "$result" || "$(cat "$result")" != OK ]]; then
    echo "Failed $id $action"
    cat "$result" || true
    exit 1
  fi
  xcrun simctl terminate "$device" "$id"
  test -s "$(database "$id")"
  test ! -e "$(sandbox "$id")/Library/Application Support/default.store"
  echo "PASS $id $action"
}
install_fixture "$base" 1
install_fixture "$base.peer" 1
test "$(sandbox "$base")" != "$(sandbox "$base.peer")"
probe "$base" seed 45
probe "$base.peer" seed 90
probe "$base" verify 45
probe "$base.peer" verify 90
install_fixture "$base" 2
probe "$base" upgrade 45
for kind in broken foreign; do
  id="$base.$kind"
  install_fixture "$id" 1
  probe "$id" "$kind" 0
  db="$(database "$id")"
  before="$(sqlite3 -readonly "$db" 'SELECT ZKEY, hex(ZPAYLOAD) FROM ZLOCALTABLE;')"
  test -n "$before"
  probe "$id" blocked 0
  test "$before" = "$(sqlite3 -readonly "$db" 'SELECT ZKEY, hex(ZPAYLOAD) FROM ZLOCALTABLE;')"
  echo "PASS preserved $kind fixture"
done
