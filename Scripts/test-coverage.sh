#!/bin/sh
# SwiftPM's JSON report can omit executable targets. Read the app's own coverage
# map with the merged test profile, counting all code in Sources exactly once.
set -eu
cd "$(dirname "$0")/.."
bin=$(swift build --show-bin-path)
export LLVM_PROFILE_FILE="$bin/coverage-%p.profraw"
swift test --enable-code-coverage
xcrun llvm-cov report "$bin/Schnaps" -instr-profile="$bin/codecov/default.profdata" "$PWD/Sources"
