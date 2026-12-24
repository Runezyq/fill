[![Fill, AI quotas and costs in your Mac menu bar](site/assets/cover-en.png)](https://runezyq.github.io/fill/?lang=en)

<p align="center">
  <a href="https://github.com/Runezyq/fill/releases/download/v1.0.3/Fill-1.0.3-macOS-arm64.dmg"><b>Download for Mac</b></a> ·
  <a href="https://runezyq.github.io/fill/?lang=en#demo">Try the menu bar</a> ·
  <a href="https://runezyq.github.io/fill/?lang=en#film">Watch 48 seconds</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="README.md">简体中文</a>
</p>

<p align="center">
  <img alt="Version" src="https://img.shields.io/github/v/release/Runezyq/fill?style=flat-square">
  <img alt="License" src="https://img.shields.io/github/license/Runezyq/fill?style=flat-square">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?style=flat-square">
  <img alt="Free" src="https://img.shields.io/badge/price-free-brightgreen?style=flat-square">
</p>

# Fill

**Track AI coding quota, reset times and estimated costs from your Mac menu bar. Free and open source.**

You give a test run ten minutes. When you switch back, you find it spent nine of them waiting for approval.

Fill shows what your AI coding tools are doing in the Mac menu bar. See when a task needs you, then check how much quota you have left and when it resets before starting another run.

## Features

- **Menu bar capsule**: see running tasks, approval waits and low quota at a glance
- **Subscriptions**: five-hour and weekly windows, last good reading kept on failure
- **API spending**: tracked by endpoint, with CC Switch import and spending alerts
- **Project usage**: grouped by working directory across tools
- **Share cards**: put usage snapshots on your GitHub profile, auto-updated

## Install

[1.0.3 Still · Build 50](https://github.com/Runezyq/fill/releases/tag/v1.0.3) is free for Apple silicon Macs running macOS 14 or later. Drag Fill from the [disk image](https://github.com/Runezyq/fill/releases/download/v1.0.3/Fill-1.0.3-macOS-arm64.dmg) into Applications, or use Homebrew.

```sh
brew install --cask runezyq/tap/fill
```

This build is ad hoc signed and **has not been notarized by Apple**. Check the [SHA-256 digest](https://github.com/Runezyq/fill/releases/download/v1.0.3/Fill-1.0.3-macOS-arm64.dmg.sha256). Keep a copy of your previous app and ledger. If you need to restore a JSON backup, do it in the older version before upgrading. [Migration and rollback](docs/MIGRATION.md#before-you-switch)

<details>
<summary>Menu bar, data and permissions</summary>

In Settings → Menu Bar, enable the capsule and select “Show only agent activity”. Click it for details, including quotas and account information. Your system notifications stay as configured. The iPhone app builds from source and requires iOS 17 or later.

Fill counts usage locally. Update checks, quota requests, currency rates, cloud sync and GitHub operations contact their respective services. The account helper can change a local login or API configuration at your request. Remove email addresses, credentials, conversations and local paths from bug reports.

[Connect tools](docs/AGENT-BRIDGE.md) · [Custom cards](docs/MODULES.md) · [Build and test](docs/BUILD.en.md)

</details>

## Read the water level

**On a subscription**, lower water means less quota left. An empty bowl means you’ve run out. A dash means there isn’t a reliable reading. [Antigravity](docs/ANTIGRAVITY.md) shows separate five-hour and weekly windows for Gemini and Claude / GPT. If a refresh fails, you can still see the last reading, when it was taken and what went wrong. A family plan shows the shared pool.

**With an API key**, Fill tracks tokens and spending by endpoint. If a proxy rotates upstream accounts, your [Codex](docs/CODEX-API.md) usage stays together. Import an endpoint from CC Switch, enter what your provider billed you and set a spending alert.

[![A 30-day sample with a usage trend and a breakdown by tool](site/assets/film/overview-en.webp)](https://runezyq.github.io/fill/?lang=en#preview)

## See what went into the estimate

Compare the last 5 hours, 24 hours, 7 days, 30 days or 90 days. Switch between tokens and estimated API cost. Click a bubble to see one tool’s trend.

The sample above has **157,496,147 tokens**. Fill found rates for 152,242,031 of them. The other 5,254,116 still count toward usage. Open the reading details to check coverage. A model name alone won’t tell Fill the speed tier, so the tier stays unknown. Check your provider’s bill for actual charges.

## Share a snapshot on GitHub

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-stats-en-dark.svg">
    <img alt="Sample total and usage by tool" src="site/assets/sample-stats-en.svg" width="400">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-daily-en-dark.svg">
    <img alt="Sample daily usage, peak and active days" src="site/assets/sample-daily-en.svg" width="400">
  </picture>
</p>

These cards were made in 1.0.2 with the same 30 days of sample data as the 1.0.1 overview above.

Pick the tools and dates, preview at phone width or save a PNG. If you’re signed in to GitHub CLI, Fill looks for your public profile repository. Paste the image references into your README once. Review the repository, branch and all four files before turning on automatic updates.

Automatic publishing, cost and daily data files are off by default. Publishing updates all four SVGs, light and dark versions of both cards, even if you embed only one. Unrelated changes or unpushed commits stop the update. [Publishing checks and visibility](GITHUB-CARDS.md)


[Website](https://runezyq.github.io/fill/?lang=en) · [Report an issue](https://github.com/Runezyq/fill/issues) · [Credits](CREDITS.md)

## Feedback

Questions and suggestions go to [GitHub Issues](https://github.com/Runezyq/fill/issues). Remove email addresses, credentials, conversations and local paths from bug reports.

## License

Fill is released under GPL-3.0, subject to the additional terms set out in [LICENSE](LICENSE). Derivative works must retain those additional terms.

