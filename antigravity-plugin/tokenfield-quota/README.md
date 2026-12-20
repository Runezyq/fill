# Fill 额度桥接（Antigravity 插件）

插件将会话用量和账户额度写到本机，Fill 从这里读取并显示在概览、实时进度和菜单栏。

- 会话钩子在任务运行时更新 `~/.gemini/antigravity/plugin_data/tokenfield-quota/quota-bridge.json`，记录脱敏的用量统计。
- Antigravity 管理的插件后台服务每分钟用官方 `agy usage --json` 查询账户额度，更新同一目录的 `account-quota.json`。该命令只查询额度，不启动对话或调用模型。

## 读数与异常

1.3.0 分别记录 Gemini 和 Claude / GPT 的 5 小时、周额度。重置时间以服务返回值为准。某一档缺失时不拿另一档、别的模型组或停用账号补齐。仅有旧版桥接数据时，存在多个可疑来源或相同时间的冲突读数也不作为当前值。

查询失败会保留最近一次成功的 `account-quota.json`，并在同目录的 `account-quota-status.json` 中记录时间、格式版本和错误类型。不会保存命令的原始输出。成功后自动清除故障标记。已有后台进程在下次正常加载后使用新版逻辑。

Fill 在本机读取文件。查询账户额度时，已登录的 Antigravity CLI 需要连接服务商。断网时，应用显示历史读数和失败原因。超过 3 分钟未更新或已经到期的读数不参与提醒和切换。

## 安装

```bash
bash ./install.sh
```

需要 Node.js 和 Antigravity CLI 1.5.22 或更新版本。CLI 应使用与 Antigravity 桌面应用相同的 Google 账号。安装脚本将插件写入 `~/.gemini/config/plugins/tokenfield-quota/`，并在全局配置中启用该插件的额度后台服务。打开 Antigravity 和 Fill 后，在「概览 → Antigravity」查看 5 小时、7 天剩余额度、各自重置时间与更新时间。

已打开 Antigravity 时，可退出并重新打开一次以加载新增的后台服务。要在终端单次核对，可运行：

```bash
node ~/.gemini/config/plugins/tokenfield-quota/scripts/refresh-account-quota.mjs --once
```

[Google 官方额度查询](https://antigravity.google/docs/cli/commands/usage/) · [Antigravity 插件后台服务](https://antigravity.google/docs/sidecars/)
