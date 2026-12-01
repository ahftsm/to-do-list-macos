#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")/.." && pwd)"
cd "$project"
source Scripts/toolchain.sh

sdk="$(planner_sdk)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
xcrun swiftc -j 8 -swift-version 5 -sdk "$sdk" -target "$(uname -m)-apple-macos14.0" \
    -module-name ToDoList -D PLANNER_STANDALONE_TESTS \
    Sources/ToDoList/*.swift Tests/ToDoListTests/PlannerTests.swift -o "$stage/VerifyPlanner"
"$stage/VerifyPlanner"
