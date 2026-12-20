#!/bin/sh
# Builds build/Turvy.app from the Swift package.
# SIGN_ID: codesign identity. Default "-" (ad-hoc). An ad-hoc signature's designated
# requirement is the binary's hash, so each rebuild would lose Accessibility access;
# ad-hoc builds therefore get a requirement on the bundle identifier alone.
set -eu
cd "$(dirname "$0")"

# SwiftPM's default build system (Xcode 27.3) links through `swiftc --sysroot`, from which clang does not
# read the SDK version: the binary records SDK 15.0, and AppKit then draws pre-macOS 26 controls.
# -isysroot lets clang record the real SDK version.
# Universal binary, so release downloads run on Intel Macs too.
set -- -c release --arch arm64 --arch x86_64
swift build "$@" \
  -Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$(xcrun --show-sdk-path)"
app=build/Turvy.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build "$@" --show-bin-path)/Turvy" "$app/Contents/MacOS/Turvy"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [ "${SIGN_ID:--}" = "-" ]; then
  codesign --force --options runtime --sign - \
    -r='designated => identifier "dev.turvy.Turvy"' "$app"
else
  codesign --force --options runtime --sign "$SIGN_ID" "$app"
fi
echo "$app"
