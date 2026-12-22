#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
helper="build/Power Watch.app/Contents/Helpers/local.powerwatch.backpack"
if [[ ! -x "$helper" || ! -f build/BackpackDigest.swift ]]; then
  echo "Run zsh ./build.sh --no-install first" >&2
  exit 1
fi
tmp=$(mktemp -d "$PWD/build/backpack-tests.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/Contents/Helpers"
cp "$helper" "$tmp/Contents/Helpers/"
xcrun swiftc -swift-version 5 -parse-as-library -D BACKPACK_TESTING Sources/BackpackProtocol.swift \
  Sources/BackpackInstaller.swift Backpack/Lease.swift Backpack/Watchdog.swift build/BackpackDigest.swift \
  Tests/BackpackTests.swift -o "$tmp/test"
codesign --force --options runtime -s - "$tmp/test"
"$tmp/test"
