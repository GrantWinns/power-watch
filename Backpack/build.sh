#!/bin/zsh
# Sign inside out. Pin the exact bytes before building the app, including both
# architecture-specific signatures for the privileged XPC connection.
set -euo pipefail
cd "${0:A:h:h}"
helper="build/Power Watch.app/Contents/Helpers/local.powerwatch.backpack"
mkdir -p "${helper:h}"
for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -parse-as-library -target $arch-apple-macos14.0 \
    Sources/BackpackProtocol.swift Backpack/Lease.swift Backpack/Watchdog.swift -o build/Backpack-$arch
done
lipo -create build/Backpack-arm64 build/Backpack-x86_64 -output "$helper"
codesign --force --options runtime --identifier local.powerwatch.backpack -s "${CODE_SIGN_IDENTITY:--}" "$helper"
digest=$(shasum -a 256 "$helper" | cut -d' ' -f1)
hashes=()
for arch in arm64 x86_64; do
  hash=$(codesign -dv --verbose=4 --arch "$arch" "$helper" 2>&1 | sed -n 's/^CDHash=//p')
  [[ ${#hash} -eq 40 ]] || exit 1
  hashes+=("$hash")
done
cat > build/BackpackDigest.swift <<SWIFT
enum BackpackDigest {
    static let sha256 = "$digest"
    static let hashes = ["$hashes[1]", "$hashes[2]"]
}
SWIFT
