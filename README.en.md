<p align="center">
  <a href="https://runezyq.github.io/fill/?lang=en">
    <img src="site/assets/cover-en.png" alt="Fill, measured to the rim, quiet till reset" width="840">
  </a>
</p>

<h1 align="center">Fill</h1>

<p align="center">
  <b>Measured to the rim. Quiet till reset.</b><br>
  One calm vessel in your Mac menu bar for AI quotas, live turns, and reset tides. Local, read-only, zero prompts uploaded.
</p>

<p align="center">
  <a href="https://github.com/Runezyq/fill/releases/download/v1.0.4/Fill-1.0.4-macOS-arm64.dmg"><b>Download for Mac</b></a> ·
  <a href="https://runezyq.github.io/fill/?lang=en#demo">Menu bar</a> ·
  <a href="https://runezyq.github.io/fill/?lang=en#film">Watch 17 seconds</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="README.md">简体中文</a>
</p>

---

You give a test run ten minutes. When you switch back, you find it spent nine of them waiting for approval.

Fill gathers Antigravity, Codex, Claude Code, Gemini CLI, Cursor, and third-party agents into your Mac menu bar. Healthy balances stay monochrome ink; tight windows turn ochre; critical levels warn in cinnabar.

## Five planes, dawn to midnight

Five native workspaces live inside one macOS toolbar, filling the window cleanly without clutter.

| Workspace | Note | What it shows |
|---|---|---|
| **Overview** | Measured to the rim, quiet till reset | Primary waterline, dual-window quotas, exact reset times, Things 3 / Reminders auto-sync, and 14-day rhythm |
| **Activity** | Every turn kept in view | Live tasks, approval alerts, 30-minute pulse grid, and one-click host switching |
| **Accounts** | Each account in its glaze | Side-by-side 5-hour & 7-day timelines and calm switch guidance |
| **Share** | Shareable in fine crackle | Five plain controls for local light/dark GitHub profile cards and monthly/yearly keepsakes |
| **Ledger** | Every charge on the scroll | Monthly fixed spend, renewal calendar, and clean statements |

<p align="center">
  <a href="https://runezyq.github.io/fill/?lang=en#preview">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="site/assets/film/dark-en.webp">
      <img alt="Fill single-screen overview with direct local Antigravity and Codex quotas" src="site/assets/film/overview-en.webp" width="840">
    </picture>
  </a>
</p>

## Read the waterline

- **On a subscription**, lower water means less quota left. Unavailable sources show a quiet dash instead of stale numbers. [Antigravity](docs/ANTIGRAVITY.md) reads local quotas directly without installing a plugin, tracking Gemini and Claude / GPT 5-hour and weekly pools separately.
- **With an API key**, Fill tracks tokens and spending by endpoint for [Codex](docs/CODEX-API.md), imports routes from CC Switch, and lets you set spending alerts.
- **Transparent coverage.** The 30-day sample totals **157,496,147 tokens**: 152,242,031 with known reference rates and 5,254,116 counted toward usage only. Check your provider's bill for actual charges.

## Local & read-only boundary

| Reads locally | Never reads | Never uploads |
|---|---|---|
| Local session metadata, token counts, and official quota summaries | Prompt text, chat transcripts, source code, or API keys | Conversations, local paths, hostnames, or unapproved profile cards |

## GitHub profile cards

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-stats-en-dark.svg">
    <img alt="Sample total and usage by tool" src="site/assets/sample-stats-en.svg" width="400">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-daily-en-dark.svg">
    <img alt="Sample daily usage, peak and active days" src="site/assets/sample-daily-en.svg" width="400">
  </picture>
</p>

Automatic publishing, costs, and daily data files are off by default. Preview light and dark cards and confirm your target repository before publishing. [Publishing checks and visibility](GITHUB-CARDS.md)

## Install

[1.0.4 Celadon · Build 69](https://github.com/Runezyq/fill/releases/tag/v1.0.4) is free for Apple silicon Macs running macOS 14 or later. Drag Fill from the [disk image](https://github.com/Runezyq/fill/releases/download/v1.0.4/Fill-1.0.4-macOS-arm64.dmg) into Applications, or use Homebrew:

```sh
brew install --cask runezyq/tap/fill
```

This build is ad hoc signed and **has not been notarized by Apple**. Check the [SHA-256 digest](https://github.com/Runezyq/fill/releases/download/v1.0.4/Fill-1.0.4-macOS-arm64.dmg.sha256). Keep a separate copy of your previous app and ledger before upgrading. [Migration and rollback](docs/MIGRATION.md#before-you-switch)

<details>
<summary>More docs & building from source</summary>

- [Connect local tools](docs/AGENT-BRIDGE.md) · [Custom modules](docs/MODULES.md) · [Build and test](docs/BUILD.en.md)
- The iPhone app builds from source and requires iOS 17 or later. Remove emails, credentials, chats, and local paths before filing issues.

</details>

<p align="center">
  <a href="https://runezyq.github.io/fill/?lang=en">Website</a> ·
  <a href="https://github.com/Runezyq/fill/issues">Report an issue</a> ·
  <a href="CREDITS.md">Credits</a>
</p>

## License

Fill is released under GPL-3.0, subject to the additional terms set out in [LICENSE](LICENSE). Derivative works must retain those additional terms.
