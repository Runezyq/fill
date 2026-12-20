#!/bin/zsh
set -eu

task_root="${0:A:h}"
source "$task_root/scripts/select-xcode.zsh"
cd "$task_root"
task_derived="${TOKENFIELD_MAC_RELEASE_DERIVED_DATA:-$task_root/.build/MacReleaseDerivedData}"
task_product="$task_derived/Build/Products/Release/TokenfieldMac.app"
task_log="$task_root/.build/logs/mac-dmg-release-build.log"
task_release_dir="${TOKENFIELD_MAC_PACKAGE_DIR:-$task_root/releases}"
task_release_dir=${task_release_dir:A}
mkdir -p "$task_root/.build/logs" "$task_release_dir"

print '正在构建 Mac 版（Apple 芯片 arm64）…'
if ! /usr/bin/xcodebuild \
    -project "$task_root/native-ios/Tokenfield.xcodeproj" \
    -scheme TokenfieldMac -configuration Release \
    -destination 'generic/platform=macOS' \
    -derivedDataPath "$task_derived" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO \
    clean build > "$task_log" 2>&1; then
    print "编译没有完成，日志：$task_log"
    /usr/bin/tail -n 35 "$task_log"
    exit 1
fi

task_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$task_product/Contents/Info.plist")
task_build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$task_product/Contents/Info.plist")
task_temp_base="${TMPDIR:-/tmp}"
task_staging=$(/usr/bin/mktemp -d "${task_temp_base%/}/tokenfield-dmg.XXXXXX")
trap '/bin/rm -rf "$task_staging"' EXIT
task_volume="$task_staging/volume"
task_app="$task_volume/盏 · Fill.app"
task_dmg="$task_release_dir/Fill-$task_version-macOS-arm64.dmg"
mkdir -p "$task_volume"

# 临时目录不受 Desktop 文件服务影响，避免 FinderInfo 破坏签名。
/usr/bin/ditto --noextattr --norsrc "$task_product" "$task_app"
/usr/bin/xattr -dr com.apple.FinderInfo "$task_app"
/usr/bin/install -m 0644 "$task_root/scripts/tokenfield-quota-auto-resume.mjs" \
    "$task_app/Contents/Resources/tokenfield-quota-auto-resume.mjs"
# The local ad-hoc signer produces one requirement per slice. TCC records the native slice.
/bin/zsh "$task_root/scripts/build-tokenfield-approval-observer.zsh" "$task_app" arm64
/usr/bin/install -m 0755 "$task_root/scripts/tokenfield-account-helper.mjs" "$task_app/Contents/Resources/tokenfield-account-helper.mjs"
/usr/bin/install -m 0755 "$task_root/scripts/install-tokenfield-account-helper.zsh" "$task_app/Contents/Resources/install-tokenfield-account-helper.zsh"
/bin/zsh "$task_root/scripts/build-tokenfield-account-helper.zsh" "$task_app" arm64
/usr/bin/lipo "$task_app/Contents/Helpers/TokenfieldAccountHelper.app/Contents/MacOS/TokenfieldAccountHelper" -verify_arch arm64
task_extension_executable="$task_app/Contents/PlugIns/TokenfieldMacActivity.appex/Contents/MacOS/TokenfieldMacActivity"
# Xcode 的链接映射可能包含编译机绝对路径。只处理待打包副本，在最终签名前去掉本地符号。
/usr/bin/strip -S -x "$task_app/Contents/MacOS/TokenfieldMac" "$task_extension_executable"
/bin/zsh "$task_root/scripts/sign-tokenfield-mac.zsh" "$task_app"
/usr/bin/lipo "$task_app/Contents/MacOS/TokenfieldMac" -verify_arch arm64
/usr/bin/lipo "$task_extension_executable" -verify_arch arm64
task_observer_executable="$task_app/Contents/Helpers/TokenfieldApprovalObserver.app/Contents/MacOS/TokenfieldApprovalObserver"
/usr/bin/lipo "$task_observer_executable" -verify_arch arm64
/bin/ln -s /Applications "$task_volume/Applications"

print '正在构建旧版本卸载助手…'
/bin/zsh "$task_root/scripts/build-mac-uninstaller.zsh" "$task_volume" "$task_version" "$task_build"

/bin/cat > "$task_volume/安装说明.txt" <<TEXT
盏 · Fill ${task_version} · Mac 版（Apple 芯片）

安装方法
1. 从原应用导出账本，保留原应用和备份，暂停同步和后台助手后退出。请先读《迁移与回退》。
2. 新旧应用可能使用不同的数据容器。验证恢复前不要覆盖原应用或清理原有副本。
3. 首次安装可将「盏 · Fill.app」拖进「Applications」。已有同名应用请先单独保存。
4. 从「应用程序」打开「盏 · Fill」，即可开始使用。
5. 安装后可以推出此磁盘映像，无需安装 Xcode。

系统要求
macOS 14 或更新版本，仅支持 Apple 芯片（Apple Silicon / arm64）。

盏 · Fill
- 「概览」切换 Token 和 API 等值，比较近 7、30、90 天的用量和估算费用。未计价的用量单独标出。
- 「活动」分开显示 Gemini 与 Claude / GPT 的 5 小时、周额度和重置时间。首次使用请查看「Antigravity 额度说明」。
- 「设置 → 通用」可分别选择 Codex 应用内图标和菜单栏图标。两款菜单栏图标都跟随系统明暗。
- 「账号」支持添加 Codex 官方与兼容 API，从 CC Switch 选取 API 或登录对应的 OpenAI 账号。账号助手需要本机已安装 Node.js。
- 「持续任务接力」须单独选择一条会话并授权备用订阅，使用 Codex CLI 恢复一次。请阅读《Codex 计费与提醒》。
- 「设置 → 通用 → 功能模块」可选择要用的功能，或请 Agent 定制概览卡。
- 「设置 → 用量与提醒」可填写今日实付、单价、每日预算和共享周用量阈值。
- 「分享 → 用量卡片」可以直接放大四张深浅图。选择「开启自动发布…」并确认，首次更新会立即进行。旧版定时发布请重新确认分支。
- 主页 README 只需手动粘贴一次引用代码。请先查看《GitHub 主页卡片》中的公开范围和失败处理。

首次打开
本安装包采用本机签名（未经过苹果公证）。若 macOS 提示无法验证开发者，请确认来源可信后，在「系统设置 → 隐私与安全性」点击「仍要打开」，无需关闭系统安全保护。

数据与隐私
账号助手只在本机处理凭据。切换 Codex 入口会修改本机登录状态和模型提供商配置。请不要分享配置文件、保险箱或账号助手目录。
TEXT

/bin/cp "$task_root/docs/MIGRATION.md" "$task_volume/迁移与回退.md"
/bin/cp "$task_root/docs/ANTIGRAVITY.md" "$task_volume/Antigravity 额度说明.md"
/bin/cp "$task_root/GITHUB-CARDS.md" "$task_volume/GitHub 主页卡片.md"
/bin/cp "$task_root/docs/MODULES.md" "$task_volume/功能模块.md"
/bin/cp "$task_root/docs/CODEX-API.md" "$task_volume/Codex 计费与提醒.md"
/bin/cp "$task_root/docs/AGENT-BRIDGE.md" "$task_volume/第三方 Agent 接入.md"
/usr/bin/ditto --noextattr --norsrc "$task_root/antigravity-plugin/tokenfield-quota" "$task_volume/Antigravity 额度插件"

/usr/bin/python3 "$task_root/scripts/verify-release-privacy.py" "$task_volume" "$task_root" "$task_derived"
/usr/bin/hdiutil create -volname '盏 · Fill' -srcfolder "$task_volume" \
    -format UDZO -imagekey zlib-level=9 -ov "$task_dmg"
/usr/bin/hdiutil verify "$task_dmg"
(
    cd "$task_release_dir"
    /usr/bin/shasum -a 256 "${task_dmg:t}" > "${task_dmg:t}.sha256"
    /usr/bin/shasum -a 256 -c "${task_dmg:t}.sha256"
)
if [[ "${TOKENFIELD_SKIP_RELEASE_PRUNE:-0}" != 1 ]]; then
    /bin/zsh "$task_root/scripts/prune-mac-releases.zsh" "$task_release_dir"
    print '安装包目录仅保留最新两版及各自的校验文件。'
fi
print "已生成：$task_dmg"
print '这是尚未公证的本地测试包；正式分发和 iCloud 需要开发者签名与苹果公证。'
