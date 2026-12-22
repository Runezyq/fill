# Respect the active developer directory. With command line tools only, prefer stable Xcode.
if [[ -z ${DEVELOPER_DIR:-} ]]; then
  selected_xcode=$(/usr/bin/xcode-select -p 2>/dev/null || true)
  if [[ ! -x "$selected_xcode/usr/bin/xcodebuild" ]]; then
    if [[ -x /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild ]]; then
      export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
    elif [[ -x /Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild ]]; then
      export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
    fi
  fi
  unset selected_xcode
fi
