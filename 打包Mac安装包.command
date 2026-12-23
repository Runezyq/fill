#!/bin/zsh
set -eu

task_root="${0:A:h}"
source "$task_root/scripts/select-xcode.zsh"
cd "$task_root"
task_derived="${FILL_MAC_RELEASE_DERIVED_DATA:-$task_root/.build/MacReleaseDerivedData}"
task_product="$task_derived/Build/Products/Release/FillMac.app"
task_log="$task_root/.build/logs/mac-dmg-release-build.log"
task_release_dir="${FILL_MAC_PACKAGE_DIR:-$task_root/releases}"
task_release_dir=${task_release_dir:A}
mkdir -p "$task_root/.build/logs" "$task_release_dir"

print '正在构建 Mac 版（Apple 芯片 arm64）…'
if ! /usr/bin/xcodebuild \
    -project "$task_root/native-ios/Fill.xcodeproj" \
    -scheme FillMac -configuration Release \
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
task_staging=$(/usr/bin/mktemp -d "${task_temp_base%/}/fill-dmg.XXXXXX")
task_mnt=""
task_mnt_attached=0
task_rw_dmg=""
cleanup_dmg_staging() {
    if [[ "$task_mnt_attached" -eq 1 && -n "$task_mnt" ]]; then
        /usr/bin/hdiutil detach -force "$task_mnt" >/dev/null 2>&1 || true
    fi
    /bin/rm -rf "$task_staging"
}
trap cleanup_dmg_staging EXIT
task_volume="$task_staging/volume"
task_app="$task_volume/盏 · Fill.app"
task_dmg="$task_release_dir/Fill-$task_version-macOS-arm64.dmg"
mkdir -p "$task_volume"

# 临时目录不受 Desktop 文件服务影响，避免 FinderInfo 破坏签名。
/usr/bin/ditto --noextattr --norsrc "$task_product" "$task_app"
/usr/bin/xattr -dr com.apple.FinderInfo "$task_app"
/usr/bin/install -m 0644 "$task_root/scripts/fill-quota-auto-resume.mjs" \
    "$task_app/Contents/Resources/fill-quota-auto-resume.mjs"
# The local ad-hoc signer produces one requirement per slice. TCC records the native slice.
/bin/zsh "$task_root/scripts/build-fill-approval-observer.zsh" "$task_app" arm64
/usr/bin/install -m 0755 "$task_root/scripts/fill-account-helper.mjs" "$task_app/Contents/Resources/fill-account-helper.mjs"
/usr/bin/install -m 0755 "$task_root/scripts/install-fill-account-helper.zsh" "$task_app/Contents/Resources/install-fill-account-helper.zsh"
/bin/zsh "$task_root/scripts/build-fill-account-helper.zsh" "$task_app" arm64
/usr/bin/lipo "$task_app/Contents/Helpers/FillAccountHelper.app/Contents/MacOS/FillAccountHelper" -verify_arch arm64
task_extension_executable="$task_app/Contents/PlugIns/FillMacActivity.appex/Contents/MacOS/FillMacActivity"
# Xcode 的链接映射可能包含编译机绝对路径。只处理待打包副本，在最终签名前去掉本地符号。
/usr/bin/strip -S -x "$task_app/Contents/MacOS/FillMac" "$task_extension_executable"
/bin/zsh "$task_root/scripts/sign-fill-mac.zsh" "$task_app"
/usr/bin/lipo "$task_app/Contents/MacOS/FillMac" -verify_arch arm64
/usr/bin/lipo "$task_extension_executable" -verify_arch arm64
task_observer_executable="$task_app/Contents/Helpers/FillApprovalObserver.app/Contents/MacOS/FillApprovalObserver"
/usr/bin/lipo "$task_observer_executable" -verify_arch arm64
/bin/ln -s /Applications "$task_volume/Applications"

print '正在构建旧版本卸载助手…'
/bin/zsh "$task_root/scripts/build-mac-uninstaller.zsh" "$task_volume" "$task_version" "$task_build"

print '正在构建交互式安装器…'
/bin/zsh "$task_root/scripts/build-mac-installer.zsh" "$task_volume" "$task_version" "$task_build"

task_docs="$task_volume/使用说明"
mkdir -p "$task_docs" "$task_volume/.background"

/bin/cat > "$task_docs/安装说明.txt" <<TEXT
盏 · Fill ${task_version} · Mac 版（Apple 芯片）

安装方法
1. 升级前请保留原应用和账本的独立副本。暂停同步、自动发布和接力后退出旧版。请先读《迁移与回退》。
2. 此版已移除应用内备份与恢复。如需从旧 JSON 恢复账本，请先在支持该格式的旧版完成并核对。
3. 你可以直接将「盏 · Fill.app」拖进右侧「Applications」，也可以打开下方的「安装 盏 · Fill.app」交互式安装器完成拖拽安装（自动校验签名并在升级时原子替换）。已有同名应用请先单独保存。
4. 从「应用程序」打开「盏 · Fill」，即可开始使用。
5. 安装后可以推出此磁盘映像，无需安装 Xcode。

系统要求
macOS 14 或更新版本，仅支持 Apple 芯片（Apple Silicon / arm64）。

盏 · Fill
- 「概览」切换 Token 和 API 等值，比较近 5 小时、24 小时或 7、30、90 天的用量和估算费用。点「读数来源」核对已计价和未计价的用量。
- 「活动」分开显示 Gemini 与 Claude / GPT 的 5 小时、周额度和重置时间。首次使用请查看「Antigravity 额度说明」。
- 在「设置 → 通用」选择 Codex 应用内图标，在「设置 → 菜单栏」选择菜单栏图标。启用菜单栏胶囊后可选「只显示 Agent 活动」。
- 「账号」支持添加 Codex 官方与兼容 API，从 CC Switch 选取 API 或登录对应的 OpenAI 账号。账号助手需要本机已安装 Node.js。
- 「持续任务接力」须单独选择一条会话并授权备用订阅，使用 Codex CLI 恢复一次。请阅读《Codex 计费与提醒》。
- 「设置 → 通用 → 功能模块」可选择要用的功能，或请 Agent 定制概览卡。
- 「设置 → 通用 → 用量与提醒」可填写今日实付、单价、每日预算和共享周用量阈值。
- 在「分享 → 主页卡片」预览深浅两套图。登录 GitHub CLI 后可自动识别个人主页仓库。点「预览并开启…」，核对仓库、分支和公开内容，确认后点「开启并发布」。
- 主页 README 只需手动粘贴一次引用代码。请先查看《GitHub 主页卡片》中的公开范围和失败处理。

首次打开
本安装包采用本机临时签名，未经 Apple 公证。请先核对发行页提供的 SHA-256 校验值。若 macOS 提示无法验证开发者，请确认来源可信后，在「系统设置 → 隐私与安全性」点击「仍要打开」，无需关闭系统安全保护。

数据与隐私
账号助手只在本机处理凭据。切换 Codex 入口会修改本机登录状态和模型提供商配置。请不要分享配置文件、保险箱或账号助手目录。
TEXT

/bin/cp "$task_root/docs/MIGRATION.md" "$task_docs/迁移与回退.md"
/bin/cp "$task_root/docs/ANTIGRAVITY.md" "$task_docs/Antigravity 额度说明.md"
/bin/cp "$task_root/GITHUB-CARDS.md" "$task_docs/GitHub 主页卡片.md"
/bin/cp "$task_root/docs/MODULES.md" "$task_docs/功能模块.md"
/bin/cp "$task_root/docs/CODEX-API.md" "$task_docs/Codex 计费与提醒.md"
/bin/cp "$task_root/docs/AGENT-BRIDGE.md" "$task_docs/第三方 Agent 接入.md"
/usr/bin/ditto --noextattr --norsrc "$task_root/antigravity-plugin/fill-quota" "$task_docs/Antigravity 额度插件"

print '正在生成安装包背景图…'
/usr/bin/xcrun swift "$task_root/scripts/render-dmg-background.swift" "$task_volume/.background/background.tiff"

/usr/bin/python3 "$task_root/scripts/verify-release-privacy.py" "$task_volume" "$task_root" "$task_derived"

task_rw_dmg="$task_staging/rw.dmg"
task_mnt="$task_staging/mnt"
mkdir -p "$task_mnt"

/usr/bin/hdiutil create -volname '盏 · Fill' -srcfolder "$task_volume" \
    -fs HFS+ -format UDRW -ov "$task_rw_dmg"
task_mnt_attached=1
/usr/bin/hdiutil attach -nobrowse -noverify -noautoopen -readwrite \
    -mountpoint "$task_mnt" "$task_rw_dmg"
/usr/bin/python3 "$task_root/scripts/write-dmg-dsstore.py" \
    "$task_mnt" '盏 · Fill' "$HOME" "$task_root" "$task_derived" "$task_staging"
/usr/bin/SetFile -a V "$task_mnt/.background"
/usr/bin/hdiutil detach "$task_mnt"
task_mnt_attached=0
task_mnt=""
/usr/bin/hdiutil convert "$task_rw_dmg" -format UDZO -imagekey zlib-level=9 -ov -o "$task_dmg"
/usr/bin/hdiutil verify "$task_dmg"
(
    cd "$task_release_dir"
    /usr/bin/shasum -a 256 "${task_dmg:t}" > "${task_dmg:t}.sha256"
    /usr/bin/shasum -a 256 -c "${task_dmg:t}.sha256"
)
if [[ "${FILL_SKIP_RELEASE_PRUNE:-0}" != 1 ]]; then
    /bin/zsh "$task_root/scripts/prune-mac-releases.zsh" "$task_release_dir"
    print '安装包目录仅保留最新两版及各自的校验文件。'
fi
print "已生成：$task_dmg"
print '这是尚未公证的本地测试包；正式分发和 iCloud 需要开发者签名与苹果公证。'
