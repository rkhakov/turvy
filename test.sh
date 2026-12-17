#!/bin/sh
# Runs the tests. When the active developer directory is Command Line Tools, Testing.framework is not on
# the default search path. Under Xcode these paths do not exist, and Xcode's own Testing is used.
set -eu
cd "$(dirname "$0")"
D=$(xcode-select -p)
F=$D/Library/Developer/Frameworks
L=$D/Library/Developer/usr/lib
if [ -d "$F" ]; then
  exec swift test -Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L"
fi
exec swift test
