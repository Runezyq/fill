#!/bin/zsh
# Run on a logged-in Mac. The test window never takes keyboard focus.
set -euo pipefail
root=${0:A:h:h}
source "$root/scripts/select-xcode.zsh"
scratch=${1:-"$root/.build/native-checks/page-switches"}
mkdir -p "$scratch/module-cache"
swiftc -parse-as-library -target arm64-apple-macos14.0 -module-cache-path "$scratch/module-cache" \
  "$root/native-ios/Tokenfield/App/MacPageNavigation.swift" \
  "$root/native-ios/Tokenfield/App/MacPageHost.swift" \
  "$root/native-ios/Tokenfield/App/PageUpdates.swift" \
  "$root/native-ios/Tests/MacPageTransitions/PageTransitionChecks.swift" \
  -o "$scratch/PageTransitionChecks"
"$scratch/PageTransitionChecks"
