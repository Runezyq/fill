# Fill

[Website and demo](https://runezyq.github.io/fill/?lang=en)　[Download for Mac](https://github.com/Runezyq/fill/releases/latest)　[Changelog](CHANGELOG.md)　[简体中文](README.md)

A small cup in your Mac menu bar shows how much AI quota remains. See which agent is working, when its limits reset, and what today’s API calls cost.

[![Fill’s overview and menu bar panel, shown with sample data](site/assets/cover-en.png)](https://runezyq.github.io/fill/?lang=en#demo)

## Reading the cup

The water tracks the lower remaining percentage of the active tool’s current quota windows. Empty means zero. A dash means there is no reliable single reading. Hover to see the source. API routes show spending without converting an alert threshold into a balance.

## Install

[Download Fill 1.0.0 · Build 23](https://github.com/Runezyq/fill/releases/download/v1.0.0/Fill-1.0.0-macOS-arm64.dmg)　[Checksum](https://github.com/Runezyq/fill/releases/download/v1.0.0/Fill-1.0.0-macOS-arm64.dmg.sha256)　[Build from source](docs/BUILD.en.md)

Requires Apple silicon and macOS 14 or later. Open the DMG, drag Fill to Applications and connect your tools in Settings. Alternatively, use Homebrew.

```sh
brew install --cask runezyq/tap/fill
```

The app is ad hoc signed and has not been notarized by Apple. Check the [release digest](https://github.com/Runezyq/fill/releases/tag/v1.0.0). Switching from an older installation? **Keep your existing app and export your ledger first.** Follow the [migration guide](docs/MIGRATION.md#before-you-switch). The iOS target requires iOS 17 or later and is available as source.

## Start in the menu bar

**Follow a task.** Connect your tools in Settings. When the local log includes activity, you can see file edits, tests or pending approvals in the menu bar. Open Activity to see more.

**Check the next reset.** [Antigravity](docs/ANTIGRAVITY.md) shows separate five-hour and seven-day windows for Gemini and Claude / GPT. A failed refresh leaves the last successful reading visible with its timestamp and the reason for the failure. Shared limits apply to the whole pool.

**Review costs.** [Codex](docs/CODEX-API.md) distinguishes subscription limits from API usage. Compatible APIs are grouped by endpoint, even when a proxy rotates upstream accounts. Import an endpoint from CC Switch, enter an actual charge or set a spending reminder. Compare 7, 30 or 90 days by tokens or estimated API value. Estimates are kept separate from payments.

**Pick the tools you need.** Enable activity, accounts, the ledger, spending, calendar or sharing individually. See [local agent integration](docs/AGENT-BRIDGE.md) and [custom overview cards](docs/MODULES.md).

## Share a chart

Choose the tools, period and theme in the sharing view. Export a PNG or preview your profile cards. Both examples below use sample data.

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-stats-en-dark.svg">
    <img alt="Sample usage by coding tool" src="site/assets/sample-stats-en.svg" width="49%">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="site/assets/sample-daily-en-dark.svg">
    <img alt="Sample daily token usage" src="site/assets/sample-daily-en.svg" width="49%">
  </picture>
</p>

Publishing is off by default. After you confirm the repository, branch and public fields, the app uses local Git to publish four SVGs for light and dark appearances. Unrelated changes or unpushed commits stop the operation. Amounts and daily data files are opt-in. [Set up profile cards →](GITHUB-CARDS.md)

## Data and connections

Usage is calculated on your device. Features such as exchange rates, update checks, provider queries, cloud sync and GitHub publishing contact their respective services. The account helper can change your local login or API configuration when you request a switch. Remove credentials, conversation text and personal paths before sharing a bug report.

[Build and test](docs/BUILD.en.md)　[Issues](https://github.com/Runezyq/fill/issues)　[Credits](CREDITS.md)
