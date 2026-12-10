#!/usr/bin/env bash
# Pinned toolchain for ios-testflight.yml: exact Xcode (fail if absent),
# checksum-pinned XcodeGen, then the existing icon generator.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."

: "${XCODE_VERSION:?}" "${XCODEGEN_VERSION:?}" "${XCODEGEN_SHA256:?}"

XCODE_APP="/Applications/Xcode_${XCODE_VERSION}.app"
if [[ ! -d "$XCODE_APP" ]]; then
    echo "::error::Pinned Xcode ${XCODE_VERSION} is not installed on this runner image (${XCODE_APP})."
    ls -d /Applications/Xcode*.app 2>/dev/null || true
    exit 1
fi
sudo xcode-select -s "$XCODE_APP/Contents/Developer"
ACTUAL="$(xcodebuild -version | awk '/^Xcode /{print $2}')"
if [[ "$ACTUAL" != "$XCODE_VERSION" && "$ACTUAL" != "$XCODE_VERSION".* ]] || (( ${ACTUAL%%.*} < 26 )); then
    echo "::error::Selected Xcode reports ${ACTUAL}; expected ${XCODE_VERSION} (>= 26)."
    exit 1
fi
echo "Xcode ${ACTUAL}, iOS SDK $(xcrun --sdk iphoneos --show-sdk-version)"

# Export keys the workflow relies on must exist in this Xcode's help text.
HELP="$(xcodebuild -help 2>&1)"
for KEY in app-store-connect manageAppVersionAndBuildNumber testFlightInternalTestingOnly; do
    if [[ "$HELP" != *"$KEY"* ]]; then
        echo "::error::xcodebuild -help does not document export option '${KEY}'."
        exit 1
    fi
done

TOOLS=".build-testflight/tools"
mkdir -p "$TOOLS"
curl -fsSL -o "$TOOLS/xcodegen.zip" \
    "https://github.com/yonaskolb/XcodeGen/releases/download/${XCODEGEN_VERSION}/xcodegen.zip"
echo "${XCODEGEN_SHA256}  $TOOLS/xcodegen.zip" | shasum -a 256 -c -
unzip -q -o "$TOOLS/xcodegen.zip" -d "$TOOLS"
XCODEGEN="$PWD/$TOOLS/xcodegen/bin/xcodegen"
"$XCODEGEN" --version
echo "XCODEGEN=$XCODEGEN" >> "${GITHUB_ENV:-/dev/null}"

# Pre-generated iOS 1024px icons are tracked in git; on macos-15-intel Homebrew
# no longer ships bottles (Tier 3) and compiling imagemagick from source fails on
# python@3.15 brew link. Use magick when present, otherwise verify the tracked
# iOS icons directly with macOS sips (1024x1024, no alpha per ITMS-90717).
ICON_MAIN="XCodeApps/Assets.xcassets/AppIcon.appiconset/icon_1024x1024.png"
ICON_TINTED="XCodeApps/Assets.xcassets/AppIcon.appiconset/icon_tinted_1024.png"
if command -v magick >/dev/null 2>&1; then
    ./scripts/genicons
elif [[ -f "$ICON_MAIN" && -f "$ICON_TINTED" ]]; then
    for ICON in "$ICON_MAIN" "$ICON_TINTED"; do
        META="$(sips -g pixelWidth -g pixelHeight -g hasAlpha "$ICON")"
        if [[ "$META" != *"pixelWidth: 1024"* || "$META" != *"pixelHeight: 1024"* || "$META" != *"hasAlpha: no"* ]]; then
            echo "::error::Tracked iOS icon ${ICON} failed validation (expected 1024x1024, hasAlpha: no)."
            echo "$META"
            exit 1
        fi
    done
    echo "Verified tracked iOS 1024px icons (skipped Homebrew imagemagick source build)."
else
    brew install imagemagick
    ./scripts/genicons
fi
