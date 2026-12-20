# 盏 · Fill

[官网与演示](https://runezyq.github.io/fill/)　[下载 Mac 版](https://github.com/Runezyq/fill/releases/latest)　[更新日志](CHANGELOG.md)　[English](README.en.md)

盏里的水，代表还能用多少。看一眼 Mac 菜单栏，就知道哪个 Agent 正在工作、离重置还有多久。用 API 时，看今天花了多少 Token 和钱。

[![Fill 概览及菜单栏演示，使用模拟数据](site/assets/cover.png)](https://runezyq.github.io/fill/#demo)

## 安装

[下载盏 · Fill 1.0.0 · Build 23](https://github.com/Runezyq/fill/releases/download/v1.0.0/Fill-1.0.0-macOS-arm64.dmg)　[校验文件](https://github.com/Runezyq/fill/releases/download/v1.0.0/Fill-1.0.0-macOS-arm64.dmg.sha256)　[构建源码](docs/BUILD.md)

适用于 Apple 芯片的 Mac，系统为 macOS 14 或更新版本。打开 DMG，将「盏 · Fill」拖入「应用程序」。首次打开，在设置里连接常用的编程助手。也可以使用 Homebrew。

```sh
brew install --cask runezyq/tap/fill
```

本版采用本机临时签名，未经 Apple 公证。请从[发行页](https://github.com/Runezyq/fill/releases/tag/v1.0.0)核对校验值。**如用过旧版，请先导出账本，保留原应用**，再按[迁移说明](docs/MIGRATION.md)核对。iPhone 版可从源码构建，需要 iOS 17 或更新版本。

## 看懂这只盏

水多，剩余额度就多。空盏表示额度用尽，短横线表示目前没有可靠的单一读数。多个窗口同时有效时，取当前工具余量较少的窗口。将鼠标停在图标上可查看来源。账号切换、额度过期或多个工具并行时，请看各自明细。API 计费看金额，不把提醒线当作余额。

## 从菜单栏开始

**看任务。** 在设置中连接你使用的工具。任务有了新事件，菜单栏会显示正在改文件、运行测试或等待确认。进入「活动」看详情。可读取的信息取决于工具写入的记录。

**看额度。** [Antigravity](docs/ANTIGRAVITY.md) 按 Gemini、Claude / GPT 分组，同时列出 5 小时和 7 天的剩余量与重置时间。读取失败时保留上次成功数据，标出时间和原因。共享账号显示整个池的余量。

**对账。** [Codex 的订阅和 API](docs/CODEX-API.md) 分开显示。通过兼容 API 调用时按入口汇总，不把轮换的上游误当成本机账号。可从 CC Switch 选取入口、录入账单金额并设置提醒。概览可按 7、30、90 天比较 Token 和 API 等值，估算金额与实际支付分开。

**只开自己用的。** 在「设置 → 通用 → 功能模块」选择活动、花费、账号、日历、账本或分享。其他工具可参考[本机接入说明](docs/AGENT-BRIDGE.md)，自定义概览卡见[功能模块](docs/MODULES.md)。

## 把一张用量图放到 GitHub

在「分享 → 用量卡片」选工具、时间范围和主题。先预览，想自己留一份就导出 PNG。下图使用示例数据。

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-stats-dark.svg">
    <img alt="总量与各工具占比示例" src="site/assets/sample-stats.svg" width="49%">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-daily-dark.svg">
    <img alt="每日用量趋势示例" src="site/assets/sample-daily.svg" width="49%">
  </picture>
</p>

自动发布默认关闭。确认目标仓库、分支和公开字段后，应用才会用本机 Git 提交深浅各两张 SVG。发现无关改动或本地提交尚未同步时停止。金额和每日明细文件需要另外选择。[设置主页卡片 →](GITHUB-CARDS.md)

## 数据与网络

用量由本机解析。工具目录、账号助手、通知和同步按需要授权。更新检查、汇率、供应商额度查询等功能会连接对应服务。账号助手按你的操作切换本机登录或 API 配置。请勿把包含凭据、真实对话或个人路径的文件附到公开反馈中。

[构建与测试](docs/BUILD.md)　[反馈问题](https://github.com/Runezyq/fill/issues)　[图标与致谢](CREDITS.md)
