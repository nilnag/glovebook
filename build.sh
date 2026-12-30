#!/bin/bash
# Build Glovebook under the external build root and verify basic simulator bundle integrity.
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

build_root="$HOME/Library/Developer/Projects/Glovebook"
derived="$build_root/Build/DerivedData"
derived_icloud="$build_root/Build/DerivedData-iCloud"
mkdir -p "$derived"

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
    echo "Release device compile succeeded."
    exit 0
fi

build_debug() {
    xcodebuild \
        -project Glovebook.xcodeproj \
        -scheme Glovebook \
        -configuration Debug \
        -sdk iphonesimulator \
        -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
        -derivedDataPath "$1" \
        build
}

build_debug "$derived"
app_bundle="$derived/Build/Products/Debug-iphonesimulator/Glovebook.app"
python3 Tests/check_signing.py --basic "$app_bundle"

# Put the default project back even if the iCloud compile fails.
trap 'python3 generate_project.py --no-icloud' EXIT
mkdir -p "$derived_icloud"
python3 generate_project.py --enable-icloud
build_debug "$derived_icloud"
echo "iCloud variant compile succeeded."
