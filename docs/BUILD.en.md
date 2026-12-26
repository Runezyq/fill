# Building Fill

[简体中文](BUILD.md) · **English**

> The public build of [Fill 1.0.4 Celadon (build 69)](https://github.com/Runezyq/fill/releases/tag/v1.0.4) for Mac is ad hoc signed and has not been notarized by Apple. Keep a separate copy of your existing installation and ledger. Read the [migration guide](MIGRATION.md#before-you-switch) before switching. Xcode 27.2 or later is recommended.

Fill is built natively with SwiftUI and local Swift Packages. Minimum deployment targets are **macOS 14** and **iOS 17**. Prebuilt Apple Silicon (`arm64`) macOS releases are distributed via GitHub Releases and Homebrew (`brew install --cask runezyq/tap/fill`); the iOS companion can be built directly from Xcode with your own signing team.

## Running & Packaging

Open `native-ios/Fill.xcodeproj` in Xcode:
- Select the `FillMac` scheme for macOS.
- Select the `Fill` scheme for iOS.

To build the Apple Silicon (`arm64`) macOS Release app from the command line:

```sh
xcodebuild -project native-ios/Fill.xcodeproj -scheme FillMac -configuration Release -destination 'generic/platform=macOS' ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

If you wish to distribute with Developer ID signing, notarization, or iCloud entitlements, configure your own signing team locally and never commit certificates or private configs.

## Running Native Tests

```sh
zsh scripts/verify-fill-native.zsh
```

Or run individual Swift packages:

```sh
swift test --package-path native-ios/Packages/FillCore
swift test --package-path native-ios/Tests/MacMonitor
swift test --package-path native-ios/Tests/MacLedgerStore
swift test --package-path native-ios/Tests/MacQuotaAlerts
GIT_ALLOW_PROTOCOL=file GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 swift test --package-path native-ios/Tests/MacGitHubCardPublisher
swift test --package-path native-mac-installer
```

## Website and helper tests

GitHub Pages serves the static `site/` directory from a project subpath. When the download changes, check the release manifest, both READMEs, the website and the Homebrew cask together. Run the local Node.js checks from the repository root.

```sh
node --test scripts/*.test.mjs
```

For local development the first `CHANGELOG.md` entry may mark the exact source version as `[Unreleased]`. The next entry must match the public download. Before publishing, update the manifest, links and changelog and run `FILL_VERIFY_RELEASE=1 node --test scripts/website.test.mjs`. Tags and this release check reject pending versions.

## Privacy & Data Boundaries

Fill processes authorized logs and usage counters locally. The signed-in Antigravity CLI queries its provider. Fill reads the resulting local files. The optional account helper can read configuration, manage credentials and switch sign-ins with user authorization. Configure publishing, sync and external notifications separately.

Quit the app before using this launch option to pause automatic publishing, remote notifications and sync for one run. Normal relaunch restores existing preferences. Other clients and standalone plug-ins continue to run.

```sh
open "/Applications/盏 · Fill.app" --args --local-review
```

## Draft a GitHub Release

Use the [release template](../.github/RELEASE_TEMPLATE.md) below the current build heading in the [changelog](../CHANGELOG.md), nesting each heading two levels deeper. Keep the pending marker until release. Use a version and a single English codename, then the Fill icon, numbered English and Chinese sections and the free Homebrew footer. Match topics and numbers across languages. Group minor changes under their topic with semicolons. Only list verified changes since the previous release, including the final fixes and performance item. Delete all template comments. Include a Thanks section only for people who gave verified public feedback, opened an issue or contributed a pull request for this release.

Run `node --test scripts/website.test.mjs`, then `node .github/release-notes.mjs`. Use `--title` or `--body` for separate fields. The command only prints the local draft.
