# Fill

Track AI coding tasks, quotas and costs in your Mac menu bar.

[Download 1.0.1 Ripple](https://github.com/Runezyq/fill/releases/download/v1.0.1/Fill-1.0.1-macOS-arm64.dmg)　[Watch the 48-second film](https://runezyq.github.io/fill/?lang=en#film)　[Try Fill](https://runezyq.github.io/fill/?lang=en#demo)　[Changelog](CHANGELOG.md)　[简体中文](README.md)

[![Fill on Mac showing 30 days of sample usage by tool](site/assets/film/overview-en.webp)](https://runezyq.github.io/fill/?lang=en#preview)

## Reading the water level

When a test suite is running in the background, a glance at the menu bar should tell you if it’s still running and how much quota you have left.

The Chinese name 盏 means a small cup. The water falls as you use your quota. An empty cup means you’ve reached the limit. A dash means Fill can’t show a reliable single reading. For API connections, Fill shows usage and costs.

## In the menu bar

1. **Follow a task.** Connect one tool to start. See when Codex runs tests, Claude Code edits files or an agent needs your approval. Open Activity for details. Each tool reports different events.
2. **Check the next reset.** [Antigravity](docs/ANTIGRAVITY.md) shows five-hour and weekly limits for Gemini and Claude / GPT separately. If a read fails, the last successful values stay visible with a timestamp and a reason. Shared quotas reflect the entire pool.
3. **Check what you spent.** [Codex](docs/CODEX-API.md) keeps subscription limits separate from API costs. When a proxy rotates upstream accounts, Fill groups usage by endpoint. Import from CC Switch, enter a charge or set a spending alert.
4. **Trace a number.** Compare tools by tokens or estimated API cost over 5 hours, 24 hours, 7 days, 30 days or 90 days. Open Sources in Overview to check local and synced totals, pricing coverage and quota windows. If a tool reports only the model, its speed multiplier stays unknown.
5. **Preview a restore.** Check monthly fees by currency, renewal dates, account changes and local connections before you replace a ledger. [Migration and recovery](docs/MIGRATION.md#before-you-switch)

Of the **157,496,147 tokens** in the example above, 152,242,031 had a price. The remaining 5,254,116 still count toward usage. Fill estimates API costs for priced tokens only. Check your provider’s bill for actual charges.

## On your GitHub profile

In Share, pick the tools and date range, then preview the cards at phone width. One shows totals by tool. The other shows peak usage and active days. Save a PNG or copy Markdown for either card or both. These cards use a separate sample.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-stats-en-dark.svg">
    <img alt="Sample usage by tool" src="site/assets/sample-stats-en.svg" width="400">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-daily-en-dark.svg">
    <img alt="Sample daily usage and active days" src="site/assets/sample-daily-en.svg" width="400">
  </picture>
</p>

Automatic publishing, costs and daily data files are off by default. Publishing updates all four light and dark SVGs, even when you embed just one. Fill checks the repository, branch and working tree. It stops if it finds unrelated edits or unpushed commits. [Publishing guide](GITHUB-CARDS.md)

## Install

**1.0.1 Ripple · Build 31** requires Apple silicon and macOS 14 or later. Open the [disk image](https://github.com/Runezyq/fill/releases/download/v1.0.1/Fill-1.0.1-macOS-arm64.dmg) and drag Fill to Applications, or use Homebrew.

```sh
brew install --cask runezyq/tap/fill
```

**Fill is free. This build is ad hoc signed and has not been notarized by Apple.** Verify the [SHA-256 checksum](https://github.com/Runezyq/fill/releases/download/v1.0.1/Fill-1.0.1-macOS-arm64.dmg.sha256). Before upgrading from 1.0.0, export your ledger and keep your old app. Check existing records after the update before importing anything. The iPhone app builds from source and requires iOS 17 or later.

## Data and permissions

Usage is calculated locally. Update checks, exchange rates, quota lookups, cloud sync and GitHub publishing contact their respective services. Account helpers can change the local login or API configuration at your request. Remove credentials, conversations, account details and local paths before filing an issue.

Choose the modules you need in Settings. See [local agent integration](docs/AGENT-BRIDGE.md) and [custom overview cards](docs/MODULES.md).

[Website](https://runezyq.github.io/fill/?lang=en)　[Release notes](https://github.com/Runezyq/fill/releases/tag/v1.0.1)　[Build and test](docs/BUILD.en.md)　[Issues](https://github.com/Runezyq/fill/issues)　[Credits](CREDITS.md)
