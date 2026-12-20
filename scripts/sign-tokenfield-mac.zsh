#!/bin/zsh
set -euo pipefail

project_dir=${0:A:h:h}
app=${1:?Missing Mac application path}
extension="$app/Contents/PlugIns/TokenfieldMacActivity.appex"

# Each bundle owns its entitlements. Sign inside out; --deep is verification only.
[[ -d "$extension" ]]
/usr/bin/codesign --force --sign - --timestamp=none \
    --entitlements "$project_dir/native-ios/Config/TokenfieldMacActivity.entitlements" "$extension"
/usr/bin/codesign --force --sign - --timestamp=none \
    --entitlements "$project_dir/native-ios/Config/TokenfieldMacLocal.entitlements" "$app"
/usr/bin/codesign --verify --deep --strict "$app"
