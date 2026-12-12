#!/bin/bash
set -euo pipefail
mkdir -p build
runtime="$(xcrun simctl list runtimes -j | jq -er '[.runtimes[] | select(.isAvailable and (.identifier | contains(".iOS-")))] | sort_by(.version | split(".") | map(tonumber)) | last.identifier // empty')"
device="$(xcrun simctl create SHUMap com.apple.CoreSimulator.SimDeviceType.iPhone-16-Plus "$runtime")"
echo "iPhone 16 Plus · $runtime"
xcrun simctl boot "$device"
command -v xcodegen || brew install xcodegen
xcodegen generate
xcodebuild -quiet -project SHUTimetable.xcodeproj -scheme SHUTimetable -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath build/Simulator build
xcrun simctl bootstatus "$device"
xcrun simctl install "$device" build/Simulator/Build/Products/Debug-iphonesimulator/SHUTimetable.app
xcrun simctl launch "$device" tw.mrhaibaoseal.shutimetable -showCampusMap
sleep 6
xcrun simctl io "$device" screenshot build/campus-screen.png
xcrun --sdk macosx swift Tests/CheckMap.swift build/campus-screen.png
