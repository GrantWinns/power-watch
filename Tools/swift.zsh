# Source from the repository root. Respect a selected Xcode or one set by CI.
if [[ -z ${DEVELOPER_DIR:-} && $(xcode-select -p) == /Library/Developer/CommandLineTools &&
      -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
export CLANG_MODULE_CACHE_PATH=${CLANG_MODULE_CACHE_PATH:-"$PWD/.swift-module-cache"}

# Some build hosts cannot launch swift-plugin-server. In that case load only
# the three Apple framework macros this app uses, from the same Xcode.
pw_host="$(dirname "$(xcrun --find swiftc)")/../lib/swift/host"
pw_plugins="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer/usr/lib/swift/host/plugins"
pw_flags=()
if [[ -f "$pw_host/libSwiftInProcPluginServer.dylib" &&
      -f "$pw_plugins/libSwiftMacros.dylib" && -f "$pw_plugins/libObservationMacros.dylib" &&
      -f "$pw_plugins/libSwiftUIMacros.dylib" ]]; then
  if [[ -z ${POWER_WATCH_MACROS:-} ]]; then
    if print 'import Observation; @Observable final class Probe {}' | xcrun swiftc -typecheck - >/dev/null 2>&1; then
      export POWER_WATCH_MACROS=default
    else
      export POWER_WATCH_MACROS=in-process
    fi
  fi
  if [[ "$POWER_WATCH_MACROS" == in-process ]]; then
    pw_flags=(-Xfrontend -in-process-plugin-server-path -Xfrontend "$pw_host/libSwiftInProcPluginServer.dylib")
    for macro in SwiftMacros SwiftUIMacros ObservationMacros; do
      pw_flags+=(-Xfrontend -load-plugin-library -Xfrontend "$pw_plugins/lib$macro.dylib")
    done
  fi
fi

powerwatch_swiftc() {
  xcrun swiftc -j 4 "${pw_flags[@]}" "$@"
}
