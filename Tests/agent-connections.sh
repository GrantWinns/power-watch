#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/pw-agent-tests.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library Sources/AgentConnections.swift Tests/AgentConnectionsTests.swift -o "$tmp/test"
"$tmp/test" "$(cd "$tmp" && pwd -P)"
