#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

if ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
    printf '%s\n' 'A selected Swift toolchain is required. Install Xcode 16+ or matching Command Line Tools on the build Mac.' >&2
    exit 1
fi

configuration="${CONFIGURATION:-release}"
signing_identity="${SIGNING_IDENTITY:--}"
cloud_container="${CLOUD_CONTAINER:-}"
cloud_environment="${CLOUD_ENVIRONMENT:-Development}"
bundle_id="${BUNDLE_ID:-com.clipharbor.desktop}"
team_id="${TEAM_ID:-}"

if [[ "$configuration" != release && "$configuration" != debug ]]; then
    printf '%s\n' 'CONFIGURATION must be release or debug.' >&2
    exit 1
fi
if [[ ! "$bundle_id" =~ ^[A-Za-z0-9.-]+$ ]]; then
    printf '%s\n' 'BUNDLE_ID must be a valid reverse-DNS identifier.' >&2
    exit 1
fi
if [[ -n "$cloud_container" ]]; then
    if [[ ! "$cloud_container" =~ ^iCloud\.[A-Za-z0-9.-]+$ || ! "$team_id" =~ ^[A-Z0-9]{10}$ || "$signing_identity" == "-" || ! -f "${PROVISIONING_PROFILE:-}" ]]; then
        printf '%s\n' 'iCloud builds require a valid CLOUD_CONTAINER, TEAM_ID, SIGNING_IDENTITY, and PROVISIONING_PROFILE.' >&2
        exit 1
    fi
    if [[ "$cloud_environment" != Development && "$cloud_environment" != Production ]]; then
        printf '%s\n' 'CLOUD_ENVIRONMENT must be Development or Production.' >&2
        exit 1
    fi
fi

swift build --configuration "$configuration" --product ClipHarbor
binary_dir="$(swift build --configuration "$configuration" --show-bin-path)"
app="$PWD/dist/Clip Harbor.app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$binary_dir/ClipHarbor" "$app/Contents/MacOS/ClipHarbor"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$app/Contents/Info.plist"

if [[ -n "$cloud_container" ]]; then
    /usr/libexec/PlistBuddy -c "Add :ClipHarborCloudContainer string $cloud_container" "$app/Contents/Info.plist"
    install -m 644 "$PROVISIONING_PROFILE" "$app/Contents/embedded.provisionprofile"
    entitlement_file="$(mktemp "${TMPDIR:-/tmp}/clipharbor-entitlements.XXXXXX")"
    trap 'unlink "$entitlement_file"' EXIT
    cat > "$entitlement_file" <<ENTITLEMENTS
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.application-identifier</key><string>$team_id.$bundle_id</string>
    <key>com.apple.developer.team-identifier</key><string>$team_id</string>
    <key>com.apple.developer.icloud-container-identifiers</key><array><string>$cloud_container</string></array>
    <key>com.apple.developer.icloud-services</key><array><string>CloudKit</string></array>
    <key>com.apple.developer.icloud-container-environment</key><string>$cloud_environment</string>
</dict>
</plist>
ENTITLEMENTS
    /usr/bin/codesign --force --sign "$signing_identity" --options runtime --entitlements "$entitlement_file" "$app"
else
    if [[ -f "$app/Contents/embedded.provisionprofile" ]]; then
        unlink "$app/Contents/embedded.provisionprofile"
    fi
    /usr/bin/codesign --force --sign "$signing_identity" "$app"
fi
/usr/bin/codesign --verify --strict "$app"
printf '%s\n' "$app"
