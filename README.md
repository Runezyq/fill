# 盏 · Fill

在 Mac 菜单栏看 AI 编程任务、额度和花费。

[下载 1.0.1 Ripple](https://github.com/Runezyq/fill/releases/download/v1.0.1/Fill-1.0.1-macOS-arm64.dmg)　[看 48 秒短片](https://runezyq.github.io/fill/#film)　[在线试用](https://runezyq.github.io/fill/#demo)　[更新日志](CHANGELOG.md)　[English](README.en.md)

[![盏的 Mac 概览，展示过去 30 天的示例数据和各工具的用量](site/assets/film/overview-zh.webp)](https://runezyq.github.io/fill/#preview)

## 为什么叫盏

后台还在跑测试，下一轮任务要不要等到额度重置再开？看一眼菜单栏就能决定。

盏把余量画成水位。水越少，离上限越近。空盏表示用完了，短横线表示暂时没有可靠的单一读数。用 API 时，菜单栏里看用量和花费。

## 从菜单栏开始

1. **看任务**　先连一个常用工具。Codex 在跑测试、Claude Code 在改文件，或有任务在等你确认，菜单栏会随新事件更新。打开「活动」看详情。能显示的内容取决于工具提供的记录。
2. **看重置时间**　[Antigravity](docs/ANTIGRAVITY.md) 分开列出 Gemini 与 Claude / GPT 的 5 小时和 7 天额度。读取失败时保留上一次成功读数，标出时间和原因。家庭共享显示整个池的余量。
3. **对账**　[Codex](docs/CODEX-API.md) 的订阅额度和 API 花费分开显示。代理轮换上游账号时，记录仍归到同一个 API 入口。可从 CC Switch 导入、填写实付金额或设置提醒。
4. **查来源**　在「概览」切换 5 小时、24 小时、7 天、30 天或 90 天，按 Token 或 API 等值比较。打开「读数来源」，核对本机与同步用量、计价范围和额度窗口。只上报模型时，倍速显示未知。
5. **恢复前先核对**　导入旧账本前，预览各币种的月费、续费日、账号增减和本机连接。对照无误后再恢复。[迁移与回退](docs/MIGRATION.md)

上图的示例共计 **157,496,147 Token**。其中 152,242,031 有单价，另外 5,254,116 仍算入用量。API 等值只估算有单价的部分，实付以服务商账单为准。

## 把用量放在 GitHub 主页

打开「分享 → 用量卡片」，选工具和时段，按手机宽度预览。总量卡看各工具的占比，每日卡看峰值和活跃天数。可以只保存 PNG，或复制一张、两张卡片的 Markdown。下面是独立的卡片示例。

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-stats-dark.svg">
    <img alt="总量与工具占比" src="site/assets/sample-stats.svg" width="400">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-daily-dark.svg">
    <img alt="每日用量和活跃天数" src="site/assets/sample-daily.svg" width="400">
  </picture>
</p>

自动发布、金额和每日明细文件默认关闭。即使只引用一张，发布也会更新深浅两套共四张 SVG。盏会检查目标仓库、分支和工作区，遇到无关改动或尚未推送的提交就会停止。[设置与发布范围](GITHUB-CARDS.md)

## 安装

**1.0.1 Ripple · Build 31** 适用于 Apple 芯片的 Mac，需要 macOS 14 或更新版本。打开 [DMG](https://github.com/Runezyq/fill/releases/download/v1.0.1/Fill-1.0.1-macOS-arm64.dmg)，将「盏 · Fill」拖入「应用程序」。也可以使用 Homebrew。

```sh
brew install --cask runezyq/tap/fill
```

**免费。本版采用本机临时签名，未经 Apple 公证。** 请核对 [SHA-256 校验文件](https://github.com/Runezyq/fill/releases/download/v1.0.1/Fill-1.0.1-macOS-arm64.dmg.sha256)。从 1.0.0 更新前请先备份账本并保留原应用，升级后先检查原有记录，无需重复导入。iPhone 版需从源码构建，要求 iOS 17 或更新版本。

## 数据与权限

用量在本机统计。更新检查、汇率、额度查询、云同步和 GitHub 发布会按功能连接相应服务。账号助手可按你的操作切换本机登录或 API 配置。反馈时请隐去密钥、对话、账号和本机路径。

在「设置 → 通用 → 功能模块」选择需要的功能。其他工具可参考[本机接入说明](docs/AGENT-BRIDGE.md)和[自定义概览卡](docs/MODULES.md)。

[官网](https://runezyq.github.io/fill/)　[发行说明](https://github.com/Runezyq/fill/releases/tag/v1.0.1)　[构建与测试](docs/BUILD.md)　[反馈问题](https://github.com/Runezyq/fill/issues)　[图标与致谢](CREDITS.md)
