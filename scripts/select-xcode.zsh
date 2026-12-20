# Honor explicit and system-selected Xcode. With only CLT selected, prefer the
# installed beta so this project can use the macOS 27.3 ActivityKit SDK.
if [[ -z ${DEVELOPER_DIR:-} ]]; then
  selected_xcode=$(/usr/bin/xcode-select -p 2>/dev/null || true)
  if [[ ! -x "$selected_xcode/usr/bin/xcodebuild" ]]; then
    if [[ -x /Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild ]]; then
      export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
    elif [[ -x /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild ]]; then
      export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    fi
  fi
  unset selected_xcode
fi
