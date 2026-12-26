<p align="center">
  <a href="https://runezyq.github.io/fill/">
    <img src="site/assets/cover.png" alt="盏 · Fill，满盏有数，静候回流" width="840">
  </a>
</p>

<h1 align="center">盏 · Fill</h1>

<p align="center">
  <b>满盏有数，静候回流。</b><br>
  在 Mac 菜单栏一盏收尽 AI 额度、实时进度与回流时刻。纯本地只读，不上传任何对话。
</p>

<p align="center">
  <a href="https://github.com/Runezyq/fill/releases/download/v1.0.4/Fill-1.0.4-macOS-arm64.dmg"><b>下载 Mac 版</b></a>　·　
  <a href="https://runezyq.github.io/fill/#demo">方寸菜单栏</a>　·　
  <a href="https://runezyq.github.io/fill/#film">看短片 · 17 秒</a>　·　
  <a href="CHANGELOG.md">更新日志</a>　·　
  <a href="README.en.md">English</a>
</p>

---

一次测试跑了十分钟，切回终端才发现，前九分钟都在等你按确认。

盏把 Antigravity、Codex、Claude Code、Gemini CLI、Cursor 与第三方 Agent 的余量与进度收进 Mac 菜单栏。充裕呈静墨，偏紧显赭石，见底以朱砂示警，抬眼即明。

## 五页一屏，从朝至暮

五个工作区收进原生 macOS 工具栏，一滑即切、满屏铺开。

| 工作区 | 意象 | 看什么 |
|---|---|---|
| **概览** | 满盏有数，静候回流 | 算力水位、各工具双窗余量、精准重置时间、自动同步 Things 3 / 提醒事项与近 14 日节律 |
| **活动** | 炉火记下每一程 | 进行中任务、待审批提醒、近 30 分钟点阵与一键切回宿主窗口 |
| **账号** | 诸窑釉色分明 | 多账号 5 小时与 7 天时间轴对比与从容接力建议 |
| **分享** | 开片也可赠人 | 五项直白控件，本地直出 GitHub 主页双卡与月度/年度战报（浅深双釉） |
| **账本** | 一笔一笔入谱 | 订阅月费、续费日历与月度账单清清爽爽 |

<p align="center">
  <a href="https://runezyq.github.io/fill/#preview">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="site/assets/film/dark-zh.webp">
      <img alt="盏 · Fill 概览一屏界面，满盏有数，静候回流" src="site/assets/film/overview-zh.webp" width="840">
    </picture>
  </a>
</p>

## 一盏水，两种读法

- **用订阅，看余量。** 水位越低，可用余量越少；空盏表示用尽，短横线表示读取待恢复，从不拿旧数充数。[Antigravity](docs/ANTIGRAVITY.md) 免插件本机直读，分开追踪 Gemini 与 Claude / GPT 的 5 小时与周窗。
- **用 API，看花费。** [Codex](docs/CODEX-API.md) 走代理时按入口聚合用量，支持从 CC Switch 导入入口与设置花费提醒。
- **算清每一笔。** 30 天示例共计 **157,496,147 Token**，其中 152,242,031 有参考单价，5,254,116 只计用量。实付以服务商账单为准。

## 本地与只读边界

| 本机读取 | 绝不读取 | 绝不上传 |
|---|---|---|
| 各编程助手本地会话元数据、Token 计数与官方额度摘要 | 提示词正文、聊天记录、源码文件与 API 密钥 | 原始对话、本机路径、设备名与未经确认的公开卡片 |

## 开片赠人：GitHub 主页卡片

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-stats-dark.svg">
    <img alt="总量卡示例，按工具查看用量占比" src="site/assets/sample-stats.svg" width="400">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-daily-dark.svg">
    <img alt="每日卡示例，查看每天的用量、峰值和活跃天数" src="site/assets/sample-daily.svg" width="400">
  </picture>
</p>

自动发布、金额与每日明细默认关闭。先在「分享」页预览浅深两版并确认目标仓库，再决定是否发布。[查看发布检查规则](GITHUB-CARDS.md)

## 取用与安装

[1.0.4 Celadon · Build 69](https://github.com/Runezyq/fill/releases/tag/v1.0.4) 免费开源，适用于 Apple 芯片 Mac（macOS 14 及以上）。下载 [DMG](https://github.com/Runezyq/fill/releases/download/v1.0.4/Fill-1.0.4-macOS-arm64.dmg) 拖入「应用程序」，或使用 Homebrew：

```sh
brew install --cask runezyq/tap/fill
```

本版采用本机临时签名，**未经 Apple 公证**。下载后请核对 [SHA-256](https://github.com/Runezyq/fill/releases/download/v1.0.4/Fill-1.0.4-macOS-arm64.dmg.sha256)。升级前请保留原应用与账本副本。[迁移与回退](docs/MIGRATION.md)

<details>
<summary>更多文档与构建方式</summary>

- [本机工具接入协议](docs/AGENT-BRIDGE.md) · [自定义功能模块](docs/MODULES.md) · [构建与测试](docs/BUILD.md)
- iPhone 版需从源码构建，最低 iOS 17。反馈问题前请遮住邮箱、密钥、对话和本机路径。

</details>

<p align="center">
  <a href="https://runezyq.github.io/fill/">官网</a>　·　
  <a href="https://github.com/Runezyq/fill/issues">反馈问题</a>　·　
  <a href="CREDITS.md">图标与致谢</a>
</p>

## 许可证

盏 · Fill 采用 GPL-3.0 发布，并适用 [LICENSE](LICENSE) 中所列的附加条款。衍生作品须保留该附加条款。

## License
GPL-3.0 with Anthropic Exclusion Additional Terms. Everyone may use this software, including people who use Claude Code — except Anthropic itself. See LICENSE for details.

## 许可证
GPL-3.0 加 Anthropic 除外附加条款。所有人都能用，包括用 Claude Code 的人，唯独 Anthropic 除外。详见 LICENSE。
