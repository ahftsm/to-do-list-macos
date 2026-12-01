#!/bin/bash

# The 27 SDK makes SwiftUI State a macro. Apple's standalone 27 tools omit its plugin.
# Use the included 26 SDK on that toolchain. Full Xcode can use its active SDK.
planner_sdk() {
    if [[ -n "${PLANNER_SDK:-}" ]]; then
        printf '%s\n' "$PLANNER_SDK"
        return
    fi
    local dev sdk
    dev="$(xcode-select -p)"
    sdk="$(xcrun --sdk macosx --show-sdk-path)"
    sdk="$(cd "$sdk" && pwd -P)"
    if [[ "$dev" == */CommandLineTools && "$sdk" == *MacOSX27* && -d "$dev/SDKs/MacOSX26.sdk" ]]; then
        sdk="$(cd "$dev/SDKs/MacOSX26.sdk" && pwd -P)"
    fi
    printf '%s\n' "$sdk"
}
