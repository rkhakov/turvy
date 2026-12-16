#!/bin/sh
# Builds build/Turvy.app from the Swift package.
# SIGN_ID: codesign identity. Default "-" (ad-hoc). An ad-hoc signature's designated
# requirement is the binary's hash, so each rebuild would lose Accessibility access;
# ad-hoc builds therefore get a requirement on the bundle identifier alone.
set -eu
cd "$(dirname "$0")"

swift build -c release
app=build/Turvy.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/Turvy "$app/Contents/MacOS/Turvy"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [ "${SIGN_ID:--}" = "-" ]; then
  codesign --force --options runtime --sign - \
    -r='designated => identifier "dev.turvy.Turvy"' "$app"
else
  codesign --force --options runtime --sign "$SIGN_ID" "$app"
fi
echo "$app"
