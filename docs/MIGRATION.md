# 更新与回退 · Upgrading Fill

[中文](#更新前) · [English](#before-you-switch)

## 更新前

1.0.4 Celadon 沿用已有存储位置。**应用内备份中心、定时备份和手动恢复入口自 1.0.2 起已移除。** 更新不会清理以前的存档。如果需要从 JSON 恢复，请先在支持该格式的旧版中完成并核对，保留独立副本。

1. 先记录账号数、最近使用日期、订阅金额、提醒设置和同步状态。暂停自动发布、账号接力及同步，正常退出原应用。
2. 使用系统备份或现有的独立副本保留原应用与账本。若来自更早的独立容器，不要把空账本写回同步位置。请勿把本机数据和凭据放进公开仓库。
3. 更新后先在本机核对原有数据，退出并重新打开，确认记录仍在。通过后再恢复同步和自动化。不要让两套助手同时运行。
4. 若记录缺失，停止写入和同步，保留现状。退出新版，使用与原账本匹配的原应用和数据副本。重新授权目录或通知前先核对应用身份。

### 旧版 JSON 仅适用于 1.0.1 等保留恢复入口的版本

从 1.0.0 更新到 1.0.1 通常无需导入。若确需在 1.0.1 使用「备份与恢复」，先预览账号增减、月费与续费日。确认恢复会替换目标账本。登录凭据、会话、助手状态、文件夹权限和发布授权均不会随账本迁移。

## Before you switch

Fill 1.0.4 Celadon keeps the same storage location; the in-app backup center, scheduled backups and manual restore were retired in 1.0.2. Existing archives are left alone. If you need to restore an old JSON export, do so in a compatible older version and verify the result first.

1. Note account counts, recent usage, subscriptions, reminders and sync status. Pause publishing, handoff and sync, then quit the app.
2. Keep independent copies of the prior app and its data. Keep private data out of public repositories.
3. Check the existing ledger after upgrading and after reopening the app. Only then resume sync and automated tasks.
4. If anything is missing, stop writes and sync. Preserve the current files and return to the matching earlier app and data. Do not run two helpers at once.

Upgrades from 1.0.0 to 1.0.1 normally reuse the ledger. The legacy restore in 1.0.1 replaces the target ledger. Logins, permissions and publishing approvals must be checked separately.

## 本地回归 · Local checks

```sh
swift test --package-path native-ios/Tests/MacLedgerStore
```

测试使用隔离目录，核对读写、重开、损坏保护、同步中途断开与保留历史存档。它不会验证个人 iCloud 账号或真实设备间同步。
