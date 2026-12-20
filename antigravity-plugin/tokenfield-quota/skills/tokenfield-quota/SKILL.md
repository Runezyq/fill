---
name: tokenfield-quota
description: Sync Antigravity token usage and 5h/7d quota consumption to Fill (盏 · Fill) for display in the macOS menu bar capsule and status reminders.
---

# Fill 额度桥接（Antigravity Plugin）

会话钩子更新本地 `quota-bridge.json`，后台服务每分钟用官方额度命令更新 `account-quota.json`。两个文件位于 `~/.gemini/antigravity/plugin_data/tokenfield-quota/`，由 Fill 读取。

## 手动同步或查看当前桥接数据

需要立即刷新账户额度时，在终端运行：

```bash
node ~/.gemini/config/plugins/tokenfield-quota/scripts/refresh-account-quota.mjs --once
```

## 隐私说明

- 仅提取数值型指标：当前模型名、输入/输出/缓存命中 Token 数、请求次数及 5h/7d 额度百分比与重置时间。
- 绝不记录或传输对话正文、代码内容、账号邮箱或认证密钥。
