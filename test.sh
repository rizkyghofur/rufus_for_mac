#!/bin/sh
set -eu
cd "$(dirname "$0")"
run_xcode() {
    xcodebuild -project Rufus.xcodeproj -scheme Rufus -configuration Debug \
        -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$PWD/build/Derived" \
        -jobs 3 -parallel-testing-enabled NO "$@"
}
run_xcode test "$@"
