#!/bin/zsh
set -euo pipefail

project=${0:A:h:h}
source "$project/scripts/select-xcode.zsh"
bundle="$1/Contents/Helpers/TokenfieldApprovalObserver.app"
shift
architectures=("$@")
[[ ${#architectures} -gt 0 ]] || architectures=("$(/usr/bin/uname -m)")
temporary=$(/usr/bin/mktemp -d /private/tmp/tokenfield-approval-observer.XXXXXX)
trap '/bin/rm -rf -- "$temporary"' EXIT
/bin/mkdir -p "$bundle/Contents/MacOS"
executables=()
for architecture in "${architectures[@]}"; do
  executable="$temporary/$architecture"
  /usr/bin/xcrun swiftc -O -target "$architecture-apple-macos14.0" \
    -module-cache-path "$temporary/module-cache" \
    "$project/scripts/tokenfield-approval-observer.swift" -o "$executable"
  executables+=("$executable")
done
/usr/bin/lipo -create "${executables[@]}" -output "$bundle/Contents/MacOS/TokenfieldApprovalObserver"
/bin/cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.fill.quota.approval-observer</string>
  <key>CFBundleExecutable</key><string>TokenfieldApprovalObserver</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleName</key><string>Fill 审批观察</string>
  <key>CFBundleDisplayName</key><string>Fill 审批观察</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - --timestamp=none "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
