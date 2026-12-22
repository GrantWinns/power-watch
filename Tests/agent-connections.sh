#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source ./Tools/swift.zsh
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pw-agent-tests.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
powerwatch_swiftc -swift-version 5 -parse-as-library Sources/AgentConnections.swift Tests/AgentConnectionsTests.swift -o "$tmp/test"
"$tmp/test" "$(cd "$tmp" && pwd -P)"
