#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
if [[ ! -f build/BackpackDigest.swift ]]; then
  echo "Run zsh ./build.sh --no-install first" >&2
  exit 1
fi
tmp=$(mktemp -d "$PWD/build/panel-tests.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -enable-testing -emit-module -emit-library \
  -module-name PowerWatch -emit-module-path "$tmp/PowerWatch.swiftmodule" \
  Sources/*.swift build/BackpackDigest.swift -o "$tmp/libPowerWatch.dylib"
xcrun swiftc -swift-version 5 -parse-as-library -I "$tmp" -L "$tmp" -lPowerWatch \
  Tests/QuickControlsTests.swift -o "$tmp/test"
"$tmp/test"
xcrun swiftc -swift-version 5 -parse-as-library -I "$tmp" -L "$tmp" -lPowerWatch \
  Tests/ReportTests.swift -o "$tmp/report"
"$tmp/report" "$tmp"
