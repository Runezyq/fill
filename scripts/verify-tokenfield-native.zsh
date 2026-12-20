#!/bin/zsh
set -euo pipefail

project_dir=${0:A:h:h}
run_dir=${1:-"$project_dir/.build/native-checks/$(date +%Y%m%d-%H%M%S)-$$"}
scratch_dir=${2:-"$run_dir"}
mkdir -p "$run_dir" "$scratch_dir/module-cache" "$scratch_dir/swiftpm-cache"
run_dir=${run_dir:A}
scratch_dir=${scratch_dir:A}

source "$project_dir/scripts/select-xcode.zsh"
export CLANG_MODULE_CACHE_PATH="$scratch_dir/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$scratch_dir/module-cache"

typeset -a suites=(
  'core:native-ios/Packages/TokenfieldCore'
  'monitor:native-ios/Tests/MacMonitor'
  'backup:native-ios/Tests/MacBackupCenter'
  'quota:native-ios/Tests/MacQuotaAlerts'
  'publisher:native-ios/Tests/MacGitHubCardPublisher'
  'installer:native-mac-installer'
)
failed=0
print -r -- "Logs: $run_dir"
for suite in "${suites[@]}"; do
  name=${suite%%:*}
  package=${suite#*:}
  log="$run_dir/$name.log"
  if swift test --disable-sandbox --cache-path "$scratch_dir/swiftpm-cache" \
      --package-path "$project_dir/$package" --scratch-path "$scratch_dir/$name" > "$log" 2>&1; then
    summary=$(awk '/Executed [0-9]+ tests?,/ {last=$0} END {sub(/^[[:space:]]+/, "", last); print last}' "$log")
    print -r -- "$name: ${summary:-Passed}"
  else
    print -ru2 -- "$name failed. See $log"
    tail -20 "$log" >&2
    failed=1
  fi
done
exit "$failed"
