#!/bin/zsh
set -eu

task_root="${0:A:h:h}"
source "$task_root/scripts/select-xcode.zsh"
task_output="${1:?请提供安装器输出目录}"
task_version="${2:?请提供应用版本}"
task_build="${3:?请提供构建号}"
task_app="$task_output/安装 盏 · Fill.app"
task_work="$task_root/.build/MacInstaller"
task_sdk=$(/usr/bin/xcrun --sdk macosx --show-sdk-path)
mkdir -p "$task_app/Contents/MacOS" "$task_app/Contents/Resources" "$task_work"

/usr/bin/xcrun swiftc -O -parse-as-library -D INSTALLER_STANDALONE \
    -target "arm64-apple-macos14.0" -sdk "$task_sdk" \
    -file-prefix-map "$task_root=." \
    "$task_root/native-mac-installer/Sources/InstallerCore/OldApplications.swift" \
    "$task_root/native-mac-installer/Sources/InstallerCore/AppBundleInstaller.swift" \
    "$task_root/native-mac-installer/Sources/Installer/InstallerApp.swift" \
    -o "$task_app/Contents/MacOS/FillInstaller"

/usr/bin/xcrun actool "$task_root/native-ios/Fill/QuotaLedgerIcon.icon" \
    --compile "$task_app/Contents/Resources" --platform macosx \
    --minimum-deployment-target 14.0 --target-device mac \
    --app-icon QuotaLedgerIcon --enable-on-demand-resources NO \
    --bundle-identifier app.fill.quota.installer \
    --output-partial-info-plist "$task_work/icon-info.plist" \
    --output-format human-readable-text --warnings --notices

/usr/bin/python3 - "$task_app" "$task_version" "$task_build" <<'PY'
from pathlib import Path
import plistlib, sys

app, version, build = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
info = {
    'CFBundleIdentifier': 'app.fill.quota.installer',
    'CFBundleExecutable': 'FillInstaller',
    'CFBundleName': '安装 盏 · Fill',
    'CFBundleDisplayName': '安装 盏 · Fill',
    'CFBundlePackageType': 'APPL',
    'CFBundleShortVersionString': version,
    'CFBundleVersion': build,
    'CFBundleLocalizations': ['zh-Hans', 'en'],
    'CFBundleIconFile': 'QuotaLedgerIcon',
    'CFBundleIconName': 'QuotaLedgerIcon',
    'LSMinimumSystemVersion': '14.0',
    'LSApplicationCategoryType': 'public.app-category.utilities',
    'NSHighResolutionCapable': True,
    'FillLatestVersion': version,
    'FillLatestBuild': build,
}
with (app / 'Contents/Info.plist').open('wb') as f:
    plistlib.dump(info, f)
PY

/usr/bin/strip -S -x "$task_app/Contents/MacOS/FillInstaller"
/usr/bin/xattr -dr com.apple.FinderInfo "$task_app"
/usr/bin/codesign --force --sign - --timestamp=none "$task_app"
/usr/bin/codesign --verify --deep --strict "$task_app"
/usr/bin/lipo "$task_app/Contents/MacOS/FillInstaller" -verify_arch arm64
print "已生成交互式安装器：$task_app"
