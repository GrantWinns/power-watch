#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source ./Tools/swift.zsh
mkdir -p build
tmp=$(mktemp -d "$PWD/build/update-tests.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
powerwatch_swiftc -swift-version 5 -parse-as-library Sources/Updates.swift Tests/UpdatesTests.swift -o "$tmp/test"
"$tmp/test"
