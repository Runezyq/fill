# 换到新版前，先备份账本

[中文](#从一份可恢复的备份开始) · [English](#before-you-switch)

## 从一份可恢复的备份开始

盏 · Fill 1.0.0（Build 23）使用独立的应用标识。此前的安装可能使用不同的数据容器、后台助手和钥匙串授权。请保留原应用和备份，先核对账本再迁移。第一次使用可以跳过迁移。

1. 在原应用中打开「设置 → 备份与恢复」。导出当前账本为 JSON，放在应用数据目录之外的私密位置。保留原应用、原来的本机备份和单独导出的文件。文件可能包含账号名、金额和备注，请勿放进公开仓库。
2. 记下日期、账号数、到期项、用量和最近一个月的月报。暂停已启用的自动发布、账号接力和跨设备同步，正常退出原应用。不要同时运行两套账号助手。
3. 在独立目录启动新构建，初次核对时可加 `--local-review`。这只暂停本次应用进程的外发与同步，不会停止另行运行的程序或插件。新应用若也有账本，请先单独导出。
4. 从「备份与恢复」选择导入，先看预览，核对份数、日期和账号。取消预览不会改写账本。确认恢复会替换目标账本，应用先为目标原数据建立保护备份。不要把它当成合并操作。
5. 关闭再打开，核对到期项和用量是否仍属于正确的账号。核对月报和计算设置，再导出一次。全部吻合后再按需连接工具。恢复时会生成新的内部记录编号，不能用两个 JSON 的字节是否完全相同来判断成功。
6. 如发现异常，先暂停同步和助手，保留两份导出文件。恢复目标应用自己的保护备份，或退出新构建，回到原应用和原数据。无需删除原来的容器。

## 需要单独处理的内容

- 可携带的账本包含账号、到期项、用量、计算设置和月度快照。单个导入文件上限为 20 MB。
- 备份不会把钥匙串凭据、登录会话、工具目录授权、通知权限、历史趋势缓存、同步日志、GitHub 发布授权和后台服务注册带到新容器。不要手动复制凭据或助手状态。
- 新构建需要重新选择本机目录、核对账号、授权通知，按需配置助手。开启发布前，请再次核对仓库地址、默认分支和公开字段。若主页仓库改过名，请先更新本地副本的 origin。
- 本地临时签名包不能据此认定有 iCloud 权限。启用云同步前，须使用有权限的签名和 CloudKit 容器，确认设备连接同一正确容器，先在一台设备验证。此步骤不会搬迁旧云端记录。

## 在隔离目录复验

测试创建两套临时文件和独立偏好，写入模拟账号、用量、到期日与月报，执行导出、导入预览、恢复、重新打开、再导出和保护备份核对。它不连接真实的账号或 iCloud。

```sh
swift test --package-path native-ios/Tests/MacBackupCenter \
  --filter testPortableLedgerAcrossApplicationContainers
```

## Before you switch

Fill 1.0.0 (build 23) uses a new application identifier. Existing installations may use different data containers and helpers. Keep your old app and exported ledger. New users can skip migration.

1. Export the ledger from **Settings → Backup and Restore** to a private location outside the container. Keep a separate copy of any existing target ledger. Pause publishing, handoff and sync before quitting the old app.
2. Launch the new build separately. Preview the JSON before confirming. Restore replaces the destination ledger and creates a protective backup first. Cancel if the preview differs from what you expect.
3. Reopen the app and check accounts, linked usage, expiries, monthly statements and calculation settings. Export again. Internal IDs are regenerated on restore. Roll back using the protective snapshot or the original app if needed.
4. Reconnect authorized folders, credentials, helpers, notifications and publishing individually. A portable ledger does not transfer login state, cached trends, journal ownership or cloud data. Verify signing and the new CloudKit container before enabling sync.

The test above exercises independent stores using synthetic data. It does not verify live iCloud or Keychain migration.
