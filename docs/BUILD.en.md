# Building Fill

[简体中文](BUILD.md) · **English**

> Both the source and the Mac download are 1.0.0 (build 23). Keep a separate copy of your existing installation and ledger. Read the [migration guide](MIGRATION.md#before-you-switch) before switching. Xcode 27.2 or later is recommended.

Fill is built natively with SwiftUI and local Swift Packages. Minimum deployment targets are **macOS 14** and **iOS 17**. Prebuilt Apple Silicon (`arm64`) macOS releases are distributed via GitHub Releases and Homebrew (`brew install --cask runezyq/tap/fill`); the iOS companion can be built directly from Xcode with your own signing team.

## Running & Packaging

Open `native-ios/Tokenfield.xcodeproj` in Xcode:
- Select the `TokenfieldMac` scheme for macOS.
- Select the `Tokenfield` scheme for iOS.

To build the Apple Silicon (`arm64`) macOS Release app from the command line:

```sh
xcodebuild -project native-ios/Tokenfield.xcodeproj -scheme TokenfieldMac -configuration Release -destination 'generic/platform=macOS' ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
```

If you wish to distribute with Developer ID signing, notarization, or iCloud entitlements, configure your own signing team locally and never commit certificates or private configs.

## Running Native Tests

```sh
zsh scripts/verify-tokenfield-native.zsh
```

Or run individual Swift packages:

```sh
swift test --package-path native-ios/Packages/TokenfieldCore
swift test --package-path native-ios/Tests/MacMonitor
swift test --package-path native-ios/Tests/MacBackupCenter
swift test --package-path native-ios/Tests/MacQuotaAlerts
GIT_ALLOW_PROTOCOL=file GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 swift test --package-path native-ios/Tests/MacGitHubCardPublisher
swift test --package-path native-mac-installer
```

## Website and helper tests

GitHub Pages serves the static `site/` directory from a project subpath. When the download changes, check the release manifest, both READMEs, the website and the Homebrew cask together. Run the local Node.js checks from the repository root.

```sh
node --test scripts/*.test.mjs
```

## Privacy & Data Boundaries

Fill processes authorized logs and usage counters locally. The signed-in Antigravity CLI queries its provider. Fill reads the resulting local files. The optional account helper can read configuration, manage credentials and switch sign-ins with user authorization. Configure publishing, sync and external notifications separately.

Quit the app before using this launch option to pause automatic publishing, remote notifications and sync for one run. Normal relaunch restores existing preferences. Other clients and standalone plug-ins continue to run.

```sh
open "/Applications/盏 · Fill.app" --args --local-review
```
