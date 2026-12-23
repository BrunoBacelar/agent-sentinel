#!/bin/zsh
set -euo pipefail
PROJECT_DIR="${0:A:h:h}"
cd "$PROJECT_DIR"
VERSION="${AGENT_SENTINEL_VERSION:-$(<"$PROJECT_DIR/../VERSION")}"
[[ "$VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]] || { print -u2 "Invalid VERSION"; exit 1; }
# macOS compares this number to decide whether an installed copy is newer.
IFS=. read -r MAJOR MINOR PATCH <<< "$VERSION"
BUILD_NUMBER=$((MAJOR * 10000 + MINOR * 100 + PATCH))
DIST_DIR="${AGENT_SENTINEL_DIST_DIR:-$PROJECT_DIR/dist}"
if [[ "${AGENT_SENTINEL_OWNER_BUILD:-0}" == "1" ]]; then DIST_DIR="$DIST_DIR/owner"; fi
swift build -c release
APP_DIR="${AGENT_SENTINEL_STAGING_DIR:-$PROJECT_DIR/work/signing}/Agent Sentinel.app"
OUTPUT_APP_DIR="$DIST_DIR/Agent Sentinel.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$APP_DIR/Contents/Library/LaunchDaemons" "$DIST_DIR/bin"
cp .build/release/AgentSentinel "$APP_DIR/Contents/MacOS/AgentSentinel"
cp .build/release/agent-sentinel "$DIST_DIR/bin/agent-sentinel"
cp .build/release/agent-sentinel "$APP_DIR/Contents/MacOS/agent-sentinel"
cp .build/release/AgentSentinelHelper "$APP_DIR/Contents/MacOS/AgentSentinelHelper"
cp Assets/AppIcon.icns "$APP_DIR/Contents/Resources/AppIcon.icns"
cp Assets/Commerce.json "$APP_DIR/Contents/Resources/Commerce.json"
if [[ "${AGENT_SENTINEL_OWNER_BUILD:-0}" == "1" ]]; then
    /usr/bin/plutil -replace distribution -string owner "$APP_DIR/Contents/Resources/Commerce.json"
    /usr/bin/plutil -replace enforceLicensing -bool false "$APP_DIR/Contents/Resources/Commerce.json"
fi
cat > "$APP_DIR/Contents/Library/LaunchDaemons/local.agentsentinel.helper.plist" <<'DAEMON'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.agentsentinel.helper</string>
<key>BundleProgram</key><string>Contents/MacOS/AgentSentinelHelper</string>
<key>ProgramArguments</key><array><string>AgentSentinelHelper</string></array>
<key>MachServices</key><dict><key>local.agentsentinel.helper</key><true/></dict>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ThrottleInterval</key><integer>10</integer>
<key>AssociatedBundleIdentifiers</key><array><string>local.agentsentinel.app</string></array>
</dict></plist>
DAEMON
cp -R .build/release/AgentSentinel_AgentSentinel.bundle "$APP_DIR/Contents/Resources/"
for language in en pt-PT es; do
    mkdir -p "$APP_DIR/Contents/Resources/$language.lproj"
    cp "Sources/AgentSentinel/Resources/$language.lproj/InfoPlist.strings" "$APP_DIR/Contents/Resources/$language.lproj/InfoPlist.strings"
done
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.agentsentinel.app</string>
<key>CFBundleName</key><string>Agent Sentinel</string>
<key>CFBundleDisplayName</key><string>Agent Sentinel</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundleExecutable</key><string>AgentSentinel</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>pt-PT</string><string>es</string></array>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocationWhenInUseUsageDescription</key><string>Agent Sentinel needs Wi-Fi network names to switch to your selected backup hotspot.</string>
<key>NSLocationUsageDescription</key><string>Agent Sentinel needs Wi-Fi network names to switch to your selected backup hotspot.</string>
</dict></plist>
PLIST
# File-provider folders can attach Finder metadata that invalidates bundle verification.
# Remove only Finder metadata from our generated bundle; preserve quarantine/security attributes.
xattr -dr com.apple.FinderInfo "$APP_DIR" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$APP_DIR" 2>/dev/null || true
if [[ -n "${AGENT_SENTINEL_SIGNING_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$AGENT_SENTINEL_SIGNING_IDENTITY" "$APP_DIR/Contents/MacOS/AgentSentinelHelper"
    codesign --force --options runtime --timestamp --sign "$AGENT_SENTINEL_SIGNING_IDENTITY" "$APP_DIR/Contents/MacOS/agent-sentinel"
    codesign --force --options runtime --entitlements Assets/AgentSentinel.entitlements --timestamp --sign "$AGENT_SENTINEL_SIGNING_IDENTITY" "$APP_DIR"
else
    codesign --force --options runtime --sign - "$APP_DIR/Contents/MacOS/AgentSentinelHelper"
    codesign --force --options runtime --sign - "$APP_DIR/Contents/MacOS/agent-sentinel"
    codesign --force --options runtime --entitlements Assets/AgentSentinel.entitlements --sign - "$APP_DIR"
fi
codesign --verify --deep --strict "$APP_DIR"
# Without it the hardened runtime never shows the Location prompt and Wi-Fi names stay hidden.
codesign -d --entitlements - --xml "$APP_DIR" 2>/dev/null | grep -q personal-information.location
"$APP_DIR/Contents/MacOS/AgentSentinel" --smoke-test
"$APP_DIR/Contents/MacOS/AgentSentinelHelper" --self-test
ARCHIVE_NAME="Agent-Sentinel-$VERSION-macos-arm64"
if [[ "${AGENT_SENTINEL_OWNER_BUILD:-0}" == "1" ]]; then ARCHIVE_NAME="$ARCHIVE_NAME-owner"; fi
ditto --noextattr --norsrc -c -k --keepParent "$APP_DIR" "$DIST_DIR/$ARCHIVE_NAME.zip"
if [[ "${AGENT_SENTINEL_OWNER_BUILD:-0}" != "1" ]]; then
    python3 "$PROJECT_DIR/scripts/verify-release.py" "$DIST_DIR/$ARCHIVE_NAME.zip"
fi
ditto --noextattr --norsrc "$APP_DIR" "$OUTPUT_APP_DIR"
print "Built: $APP_DIR"
print "Verified archive: $DIST_DIR/$ARCHIVE_NAME.zip"
