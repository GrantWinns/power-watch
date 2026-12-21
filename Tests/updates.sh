#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
mkdir -p build
tmp=$(mktemp -d "$PWD/build/update-tests.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library Sources/Updates.swift Tests/UpdatesTests.swift -o "$tmp/test"
"$tmp/test"
