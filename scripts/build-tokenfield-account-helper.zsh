#!/bin/zsh
set -euo pipefail

project=${0:A:h:h}
source "$project/scripts/select-xcode.zsh"
bundle="$1/Contents/Helpers/TokenfieldAccountHelper.app"
shift
architectures=("$@")
[[ ${#architectures} -gt 0 ]] || architectures=("$(/usr/bin/uname -m)")
temporary=$(/usr/bin/mktemp -d /private/tmp/tokenfield-account-helper.XXXXXX)
trap '/bin/rm -rf -- "$temporary"' EXIT
/bin/mkdir -p "$bundle/Contents/MacOS"
/usr/bin/xcrun swift -module-cache-path "$temporary/module-cache" -D TOKENFIELD_ACCOUNT_OWNER_TESTS \
    "$project/scripts/tokenfield-account-helper-launcher.swift"
executables=()
for architecture in "${architectures[@]}"; do
  executable="$temporary/$architecture"
  /usr/bin/xcrun swiftc -O -target "$architecture-apple-macos14.0" \
    -module-cache-path "$temporary/module-cache" \
    "$project/scripts/tokenfield-account-helper-launcher.swift" -o "$executable"
  executables+=("$executable")
done
/usr/bin/lipo -create "${executables[@]}" -output "$bundle/Contents/MacOS/TokenfieldAccountHelper"
/bin/cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.fill.quota.account-helper</string>
  <key>CFBundleExecutable</key><string>TokenfieldAccountHelper</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleName</key><string>Fill 账号助手</string>
  <key>CFBundleDisplayName</key><string>Fill 账号助手</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - --timestamp=none "$bundle"
/usr/bin/codesign --verify --strict "$bundle"

# A key prompt must fail closed when output is a regular file. No dialog or key is needed.
check=0
"$bundle/Contents/MacOS/TokenfieldAccountHelper" --prompt-codex-api-key 'example.invalid' > "$temporary/check" || check=$?
if [[ "$check" != 2 || -s "$temporary/check" ]]; then
  print -u2 '本机账号助手的密钥输出检查未通过。'
  exit 1
fi
