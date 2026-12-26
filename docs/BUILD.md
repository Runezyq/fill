# 构建 Fill

**简体中文** · [English](BUILD.en.md)

> 当前公开的 Mac 版本为 [1.0.4 Celadon（Build 69）](https://github.com/Runezyq/fill/releases/tag/v1.0.4)，采用本机临时签名，未经 Apple 公证。首次切换前请阅读[迁移与回退](MIGRATION.md)，为原安装和账本保留独立副本。建议使用 Xcode 27.2 或更新版本。

原生项目使用 SwiftUI 和本地 Swift Package，最低运行环境为 **macOS 14**、**iOS 17**。GitHub Releases 与 Homebrew Tap（`brew install --cask runezyq/tap/fill`）目前提供 Apple Silicon（`arm64`）Mac 安装包；iPhone 版可在 Xcode 中使用自己的签名编译安装。

## 运行与打包

打开 `native-ios/Fill.xcodeproj`：
- macOS 选择 `FillMac` scheme
- iOS 选择 `Fill` scheme

使用命令行构建 Apple Silicon（`arm64`）Mac Release 版本：

```sh
xcodebuild -project native-ios/Fill.xcodeproj -scheme FillMac -configuration Release -destination 'generic/platform=macOS' ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

如需正式 Developer ID 签名、公证或 iCloud 分发，请在本机自行配置签名团队，切勿提交私钥、证书或本地开发配置。

## 本地回归测试

```sh
zsh scripts/verify-fill-native.zsh
```

在有图形会话的 Apple 芯片 Mac 上，用以下命令检查原生页面容器。脚本使用无账号的合成页面，不需要辅助功能权限。24 项检查包括重复点击、快速折返、窗口缩放、关闭模块、后台计时暂停和缓存到期，也覆盖使用指南跳转、关于页恢复和延迟到达的返回事件。测试时使用较短的回收间隔，实际应用保留 60 秒。

```sh
zsh scripts/verify-fill-page-switches.zsh
```

也可以按包单独运行。

```sh
swift test --package-path native-ios/Packages/FillCore
swift test --package-path native-ios/Tests/MacMonitor
swift test --package-path native-ios/Tests/MacLedgerStore
swift test --package-path native-ios/Tests/MacQuotaAlerts
GIT_ALLOW_PROTOCOL=file GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 swift test --package-path native-ios/Tests/MacGitHubCardPublisher
swift test --package-path native-mac-installer
```

iOS 单元测试位于 `native-ios/FillTests`，UI 测试位于 `native-ios/FillUITests`，可在 Xcode Test 中运行。

## 仅在本机核对卡片和额度

退出已运行的主程序后，可打开本机安装版并保存一次核验日志。建议在不包含其他文件的临时目录运行。此命令只适用于 macOS。

```sh
open -W --stdout "$PWD/fill-review.log" "/Applications/盏 · Fill.app" --args --local-review --verify-antigravity --verify-github-cards
```

`-W` 会等待应用退出。可在另一个终端查看日志。核验进程暂停外发和同步。检查读数状态、观测时间、重置时间和是否分别生成四张深浅图。日志中的时间为 UTC，请保留在本机。退出后正常启动可恢复普通模式。旧计划需在「分享 → 主页卡片」重新确认。参见[主页卡片说明](../GITHUB-CARDS.md)。

## 官网与辅助工具

官网由 `site/` 直接部署到 GitHub Pages 的项目子路径。更新安装包时同步核对 `site/version.json`、两个 README、下载弹窗和 Homebrew 配方。使用 Node.js 运行以下命令，检查本机助手、页面导航、站点资源与下载链接。

```sh
node --test scripts/*.test.mjs
```

开发版可在 `CHANGELOG.md` 首条用 `[Unreleased]` 标明源码版本，下一条必须对应公开下载。正式发布前更新清单、下载和日志，再运行 `FILL_VERIFY_RELEASE=1 node --test scripts/website.test.mjs`。这个检查会拒绝未发布标记、不同步的构建号和不匹配的公开版本。

## 数据与隐私边界

Fill 在本机解析授权的会话日志和聚合计数。Antigravity 额度由用户已登录的 CLI 查询，应用只读取本机结果。账号助手可按授权读取配置、管理凭据和切换登录。GitHub 发布、跨设备同步和外部通知均应单独配置。

只需临时暂停自动发布、远程通知和同步时，退出应用并用下列参数重启。已保存的开关不变，其他独立运行的客户端或插件继续工作。

```sh
open "/Applications/盏 · Fill.app" --args --local-review
```

## 准备 GitHub Release 说明

从 [Release 模板](../.github/RELEASE_TEMPLATE.md) 起稿。在 [更新日志](../CHANGELOG.md) 顶部保留版本和构建号，紧接着放入模板内容。这里的一级、二级标题分别改成三级和四级，导出时会自动还原。下一次发版继续保留旧条目。

1. 标题写成 `V主版本.次版本.修订号 英文代号`，代号只用一个贴合实际变化的英文单词。正文顶部保留盏的图标。
2. 对照上个发行标签、当前源码和验证结果，只写用户能看到的实际变化。先写英文 Changelog，再写中文更新日志，逐条核对编号、范围和结果。
3. 每条用粗体主题开头。同一主题的小修复用英文或中文分号合并，可按需要增删主题。最后一条固定为「其他修复与性能优化」，只写有证据的内容。没有实证时先补验收，切勿编写改动。
4. 删掉模板注释。只有查实本轮 Issue、PR 或真实反馈，且适合公开署名时，才在分隔线上方加入 `## Thanks` 和对应贡献者。不写猜测的人名。保留免费说明和 Homebrew 命令。
5. 在项目根目录运行以下命令，第一条检查格式，第二条输出可以直接复制的 Markdown。用 `--title` 或 `--body` 分别取标题和正文。命令只读取本地文件，不会提交或发布。

```sh
node --test scripts/website.test.mjs
node .github/release-notes.mjs
```
