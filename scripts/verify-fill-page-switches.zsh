#!/bin/zsh
# Run on a logged-in Mac. The test window never takes keyboard focus.
set -euo pipefail
root=${0:A:h:h}
source "$root/scripts/select-xcode.zsh"
scratch=${1:-"$root/.build/native-checks/page-switches"}
mkdir -p "$scratch/module-cache"
swiftc -parse-as-library -target arm64-apple-macos14.0 -module-cache-path "$scratch/module-cache" \
  "$root/native-ios/Fill/App/MacPageNavigation.swift" \
  "$root/native-ios/Fill/App/MacPageHost.swift" \
  "$root/native-ios/Fill/App/PageUpdates.swift" \
  "$root/native-ios/Fill/Components/AgentSearchField.swift" \
  "$root/native-ios/Fill/Components/PlatformUI.swift" \
  "$root/native-ios/Fill/Components/GlassSelection.swift" \
  "$root/native-ios/Fill/Components/AgentSegments.swift" \
  "$root/native-ios/Fill/Features/Home/OverviewSourceMenu.swift" \
  "$root/native-ios/Tests/MacPageTransitions/PageTransitionChecks.swift" \
  -o "$scratch/PageTransitionChecks"
"$scratch/PageTransitionChecks"
