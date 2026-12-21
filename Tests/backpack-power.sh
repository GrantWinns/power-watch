#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/power-watch-power.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library Sources/BackpackPower.swift \
  Tests/BackpackPowerTests.swift -o "$tmp/test"
"$tmp/test"
