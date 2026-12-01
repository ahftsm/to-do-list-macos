#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"
source Scripts/toolchain.sh

sdk="$(planner_sdk)"
out="${1:-$project/build}"
architecture="${PLANNER_ARCH:-$(uname -m)}"
identity="${PLANNER_SIGN_IDENTITY:--}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
stage="$(mktemp -d "$out/.bundle.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

bundle="$stage/To-Do List.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp Config/Info.plist "$bundle/Contents/Info.plist"
cp Resources/ToDoList.icns "$bundle/Contents/Resources/"
xcrun swiftc -j 8 -O -swift-version 5 -sdk "$sdk" -target "$architecture-apple-macos14.0" \
    -module-name ToDoList Sources/ToDoList/*.swift -o "$bundle/Contents/MacOS/To-Do List"
codesign --force --sign "$identity" --timestamp=none --entitlements Config/ToDoList.entitlements "$bundle"
codesign --verify --strict --verbose=2 "$bundle"
ditto -c -k --sequesterRsrc --keepParent "$bundle" "$out/To-Do-List.zip"
printf '%s\n' "$out/To-Do-List.zip"
