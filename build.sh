#!/bin/bash
set -euo pipefail
out_dir="${1:-$(dirname "$0")/build}"
mkdir -p "$out_dir"
out_dir="$(cd "$out_dir" && pwd)"
cd "$(dirname "$0")"
stage="$(mktemp -d "${TMPDIR:-/tmp}/finderdesk-build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/FinderDesk.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Helpers" "$bundle/Contents/Resources"
arch="$(uname -m)"
signer="${FINDERDESK_SIGN_IDENTITY:--}"
universal="${FINDERDESK_UNIVERSAL:-0}"

compile_pair() {
    local target_arch="$1"
    local app_out="$2"
    local cli_out="$3"
    xcrun swiftc -swift-version 5 -O -target "$target_arch-apple-macosx13.0" Sources/*.swift -o "$app_out"
    xcrun swiftc -swift-version 5 -O -target "$target_arch-apple-macosx13.0" Sources/OpenRequest.swift Sources/DefaultViewer.swift CLI/main.swift -o "$cli_out"
}

if [[ "$universal" == "1" ]]; then
    compile_pair arm64 "$stage/FinderDesk-arm64" "$stage/finderdesk-arm64"
    compile_pair x86_64 "$stage/FinderDesk-x86_64" "$stage/finderdesk-x86_64"
    lipo -create "$stage/FinderDesk-arm64" "$stage/FinderDesk-x86_64" -output "$bundle/Contents/MacOS/FinderDesk"
    lipo -create "$stage/finderdesk-arm64" "$stage/finderdesk-x86_64" -output "$bundle/Contents/Helpers/finderdesk"
else
    compile_pair "$arch" "$bundle/Contents/MacOS/FinderDesk" "$bundle/Contents/Helpers/finderdesk"
fi

cp Resources/Info.plist "$bundle/Contents/Info.plist"
cp Resources/AppIcon.icns "$bundle/Contents/Resources/"
codesign --force --timestamp=none --options runtime --sign "$signer" "$bundle/Contents/Helpers/finderdesk"
codesign --force --timestamp=none --options runtime --entitlements Resources/FinderDesk.entitlements --sign "$signer" "$bundle"
codesign --verify --strict --deep "$bundle"
destination="$out_dir/FinderDesk.app"
if [[ -e "$destination" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)" != "local.finderdesk.mac" ]]; then
    echo "다른 번들이 같은 이름을 사용하고 있습니다. $destination" >&2
    exit 1
fi
ditto --norsrc --noextattr "$bundle" "$destination"
# File Provider may add a FinderInfo attribute to a new bundle in Documents.
# The signed app itself does not use FinderInfo.
xattr -d com.apple.FinderInfo "$destination" 2>/dev/null || true
codesign --verify --strict --deep "$destination"
echo "$destination"
