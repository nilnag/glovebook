#!/bin/bash
# Build Glovebook for iOS and macOS under the external build root. Nothing here starts a simulator.
# The iCloud variant is compiled too, so its code cannot break unnoticed.
set -euo pipefail
cd "$(dirname "$0")"

release=0
if [ "${1:-}" = "--release" ]; then
    release=1
    shift
fi

if [ "$#" -gt 0 ]; then
    echo "Usage: bash build.sh [--release]" >&2
    exit 2
fi

build_root="$HOME/Library/Developer/Projects/Glovebook/Build"
derived="$build_root/DerivedData"
derived_mac="$build_root/DerivedData-macOS"
derived_icloud="$build_root/DerivedData-iCloud"
mkdir -p "$derived" "$derived_mac" "$derived_icloud"

build_ios_debug() {
    xcodebuild \
        -project Glovebook.xcodeproj \
        -scheme Glovebook \
        -configuration Debug \
        -sdk iphonesimulator \
        -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
        -derivedDataPath "$1" \
        build
}

build_mac() {
    xcodebuild \
        -project Glovebook.xcodeproj \
        -scheme GlovebookMac \
        -configuration "$1" \
        -sdk macosx \
        -destination 'generic/platform=macOS' \
        -derivedDataPath "$derived_mac" \
        CODE_SIGNING_ALLOWED=NO \
        build
}

python3 generate_project.py --no-icloud

if [ "$release" -eq 1 ]; then
    xcodebuild \
        -project Glovebook.xcodeproj \
        -scheme Glovebook \
        -configuration Release \
        -sdk iphoneos \
        -destination 'generic/platform=iOS' \
        -derivedDataPath "$derived" \
        CODE_SIGNING_ALLOWED=NO \
        build
    echo "Release iOS device compile succeeded."
    build_mac Release
    echo "Release macOS compile succeeded."
    exit 0
fi

build_ios_debug "$derived"
python3 Tests/check_signing.py --basic "$derived/Build/Products/Debug-iphonesimulator/Glovebook.app"
build_mac Debug
echo "macOS compile succeeded."

# Put the default project back even if the iCloud compile fails.
trap 'python3 generate_project.py --no-icloud' EXIT
python3 generate_project.py --enable-icloud
build_ios_debug "$derived_icloud"
echo "iCloud variant compile succeeded."
