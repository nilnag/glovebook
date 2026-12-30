#!/bin/bash
# Build, verify, and optionally upload an iOS TestFlight archive under the external build root.
set -euo pipefail
cd "$(dirname "$0")"

upload=0
icloud_flag="--no-icloud"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --upload) upload=1 ;;
        --enable-icloud) icloud_flag="--enable-icloud" ;;
        *) break ;;
    esac
    shift
done

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
    echo 'Usage: bash archive-testflight.sh [--upload] [--enable-icloud] TEAM_ID BUNDLE_ID [BUILD_NUMBER]' >&2
    exit 2
fi

team_id="$1"
bundle_id="$2"
build_number="${3-1}"

if [[ ! "$build_number" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "FAIL: Invalid BUILD_NUMBER '$build_number'" >&2
    exit 2
fi

build_root="$HOME/Library/Developer/Projects/Glovebook/Build/TestFlight"
derived="$build_root/DerivedData"
archive="$build_root/Glovebook-b${build_number}.xcarchive"
export_dir="$build_root/Export-b${build_number}"
export_plist="$build_root/ExportOptions-b${build_number}.plist"

mkdir -p "$build_root" "$derived"
rm -rf "$archive" "$export_dir"

python3 generate_project.py \
    --team-id "$team_id" \
    --bundle-id "$bundle_id" \
    --build-number "$build_number" \
    "$icloud_flag"

xcodebuild \
    -project Glovebook.xcodeproj \
    -scheme Glovebook \
    -configuration Release \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$derived" \
    -archivePath "$archive" \
    -allowProvisioningUpdates \
    "DEVELOPMENT_TEAM=$team_id" \
    "GLOVEBOOK_APP_BUNDLE_IDENTIFIER=$bundle_id" \
    "CURRENT_PROJECT_VERSION=$build_number" \
    archive 2>&1 | tee "$build_root/archive-b${build_number}.log"

app_bundle="$archive/Products/Applications/Glovebook.app"
python3 Tests/check_signing.py "$app_bundle"

test -f "$app_bundle/PrivacyInfo.xcprivacy"

# Without these, sync would compile but fail on a real device.
if [ "$icloud_flag" = "--enable-icloud" ]; then
    entitlements="$build_root/entitlements-b${build_number}.plist"
    codesign -d --entitlements - --xml "$app_bundle" > "$entitlements"
    python3 - "$entitlements" "$app_bundle/Info.plist" "iCloud.$bundle_id" <<'PY'
import plistlib
import sys
from pathlib import Path

entitlements, info = (plistlib.loads(Path(path).read_bytes()) for path in sys.argv[1:3])
if "CloudKit" not in entitlements.get("com.apple.developer.icloud-services", []):
    sys.exit("FAIL: The signed app has no CloudKit entitlement.")
if sys.argv[3] not in entitlements.get("com.apple.developer.icloud-container-identifiers", []):
    sys.exit(f"FAIL: The signed app cannot use the container {sys.argv[3]}.")
if entitlements.get("aps-environment") not in ("development", "production"):
    sys.exit("FAIL: The signed app has no aps-environment entitlement, so it cannot receive sync notifications.")
if "remote-notification" not in info.get("UIBackgroundModes", []):
    sys.exit("FAIL: Info.plist has no remote-notification background mode.")
print("PASS: iCloud and push entitlements and remote-notification are present.")
PY
fi

organizer_day="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)"
organizer_archive="$organizer_day/Glovebook b${build_number} $(date +%H.%M.%S).xcarchive"
mkdir -p "$organizer_day"
ditto "$archive" "$organizer_archive"
echo "Archived: $archive"

if [ "$upload" -eq 0 ]; then
    echo "Next: re-run with --upload to push to App Store Connect / TestFlight."
    exit 0
fi

cat > "$export_plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>upload</string>
	<key>method</key>
	<string>app-store-connect</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${team_id}</string>
	<key>uploadSymbols</key>
	<true/>
</dict>
</plist>
EOF

# Pin PATH to system binaries so /usr/bin/rsync does not hit GNU rsync from Nix/Homebrew.
PATH="/usr/bin:/bin:/usr/sbin:/sbin" xcodebuild \
    -exportArchive \
    -archivePath "$archive" \
    -exportOptionsPlist "$export_plist" \
    -exportPath "$export_dir" \
    -allowProvisioningUpdates 2>&1 | tee "$build_root/upload-b${build_number}.log"
