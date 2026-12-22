#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source ./Tools/swift.zsh
mkdir -p build
tmp=$(mktemp -d "$PWD/build/internet-tests.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
powerwatch_swiftc -swift-version 5 -parse-as-library Sources/InternetCheck.swift Tests/InternetCheckTests.swift -o "$tmp/test"
"$tmp/test"
