[![盏 · Fill，在 Mac 菜单栏看 AI 额度和花费](site/assets/cover.png)](https://runezyq.github.io/fill/)

<p align="center">
  <a href="https://github.com/Runezyq/fill/releases/download/v1.0.3/Fill-1.0.3-macOS-arm64.dmg"><b>下载 Mac 版</b></a>　·　
  <a href="https://runezyq.github.io/fill/#demo">试用菜单栏</a>　·　
  <a href="https://runezyq.github.io/fill/#film">看短片 · 48 秒</a>　·　
  <a href="CHANGELOG.md">更新日志</a>　·　
  <a href="README.en.md">English</a>
</p>

<p align="center">
  <img alt="Version" src="https://img.shields.io/github/v/release/Runezyq/fill?style=flat-square">
  <img alt="License" src="https://img.shields.io/github/license/Runezyq/fill?style=flat-square">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?style=flat-square">
  <img alt="Free" src="https://img.shields.io/badge/price-free-brightgreen?style=flat-square">
</p>

# 盏 · Fill

**在 Mac 菜单栏看 AI 编程工具的剩余额度、重置时间和预估花费，免费开源。**

一次测试跑了十分钟，切回终端才发现，前九分钟都在等你按确认。

盏把 AI 编程工具的状态放进 Mac 菜单栏。任务在跑、需要确认、额度快用完，抬眼就能看见。点开菜单栏，看看手上的任务和下一次重置时间，再决定要不要开下一轮。

## 功能

- **菜单栏胶囊**：任务在跑、等确认、额度告急，抬眼可见
- **订阅看剩余**：5 小时与一周窗口，查询失败保留上次读数
- **API 看花费**：按入口统计，支持 CC Switch 导入与花费提醒
- **项目用量**：按工作目录汇总各工具用量
- **分享卡片**：用量图放进 GitHub 主页，可自动更新

## 安装

[1.0.3 Still · Build 50](https://github.com/Runezyq/fill/releases/tag/v1.0.3) 免费，适用于 Apple 芯片的 Mac，需要 macOS 14 或更新版本。将 [DMG](https://github.com/Runezyq/fill/releases/download/v1.0.3/Fill-1.0.3-macOS-arm64.dmg) 里的「盏 · Fill」拖进「应用程序」，也可以用 Homebrew。

```sh
brew install --cask runezyq/tap/fill
```

本版采用本机临时签名，**未经 Apple 公证**。下载后请核对 [SHA-256](https://github.com/Runezyq/fill/releases/download/v1.0.3/Fill-1.0.3-macOS-arm64.dmg.sha256)。升级前请保留原应用和账本副本。如需恢复旧 JSON，请先在旧版中完成。[迁移与回退](docs/MIGRATION.md)

<details>
<summary>菜单栏、数据与权限</summary>

在「设置 → 菜单栏」启用菜单栏胶囊，勾选「只显示 Agent 活动」，切号时间、额度和用量提醒就会从胶囊里隐藏。点按仍可查看详情，系统通知不变。iPhone 版需从源码构建，最低 iOS 17。

用量在本机统计。更新检查、额度查询、汇率、云同步和 GitHub 仓库操作会按功能连接相应服务。账号助手按你的操作切换本机登录或 API 配置。反馈问题前请遮住邮箱、密钥、对话和本机路径。

[本机工具接入](docs/AGENT-BRIDGE.md) · [自定义概览卡](docs/MODULES.md) · [构建与测试](docs/BUILD.md)

</details>

## 一盏水，两种读法

**用订阅，看剩余。** 水位越低，可用额度越少。空盏表示用完，短横线表示读数不足。[Antigravity](docs/ANTIGRAVITY.md) 把 Gemini 和 Claude / GPT 分开，分别看 5 小时和一周。查询失败时，仍能看见最近一次成功的读数、时间和失败原因。家庭共享读到的是整个池的余量。

**用 API，看花费。** [Codex](docs/CODEX-API.md) 走代理时，盏按你接入的 API 统计。即使代理轮换上游账号，同一入口的用量仍在一起。可以从 CC Switch 导入入口，填入账单金额，设置花费提醒。

[![过去 30 天的用量示例，左侧是每日趋势，右侧是各工具的用量](site/assets/film/overview-zh.webp)](https://runezyq.github.io/fill/#preview)

## 算清哪一笔

切换 5 小时、24 小时、7 天、30 天或 90 天，按 Token 看用量，按 API 等值看估算成本。点击一颗球，就能单独看这个工具的趋势。

上图共有 **157,496,147 Token**。其中 152,242,031 有参考单价，剩下 5,254,116 只计用量。点开「读数来源」能核对计价范围。只读到模型、读不到倍速时，盏会标为未知。实付金额以账单为准。

## 把用量放在 GitHub 主页

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-stats-dark.svg">
    <img alt="总量卡示例，按工具查看用量占比" src="site/assets/sample-stats.svg" width="400">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-daily-dark.svg">
    <img alt="每日卡示例，查看每天的用量、峰值和活跃天数" src="site/assets/sample-daily.svg" width="400">
  </picture>
</p>

两张卡片由 1.0.2 生成，和上面的 1.0.1 概览截图使用同一组 30 天示例数据。

在「分享」里选工具和时间，按手机宽度预览，也可以只保存 PNG。登录 GitHub CLI 后，盏会尝试识别你的同名公开仓库。把图片引用贴进 README，核对仓库、分支和四份文件后再开启自动更新。

自动发布、金额和每日明细默认关闭。即使主页只引用一张图，发布也会更新两张卡片的深浅版本，共四份 SVG。遇到无关改动或未推送的提交，盏会停下来。[查看发布范围与检查规则](GITHUB-CARDS.md)


[官网](https://runezyq.github.io/fill/)　·　[反馈问题](https://github.com/Runezyq/fill/issues)　·　[图标与致谢](CREDITS.md)

## 反馈

问题和建议请走 [GitHub Issues](https://github.com/Runezyq/fill/issues)。反馈前请遮住邮箱、密钥、对话和本机路径。

## 许可证

盏 · Fill 采用 GPL-3.0 发布，并适用 [LICENSE](LICENSE) 中所列的附加条款。衍生作品须保留该附加条款。
