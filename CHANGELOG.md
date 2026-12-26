# 更新日志 · Changelog

## 盏 · Fill 1.0.4（Build 69） · 2026-12-26

### V1.0.4 Celadon

<img src="https://raw.githubusercontent.com/Runezyq/fill/main/site/assets/app-icon.png" width="72" height="72" alt="盏 · Fill">

#### Changelog

1. **Flat full-bleed Mac workspace and native toolbar rail** Rebuilt all five Mac views (Overview, Activity, Accounts, Share, and Ledger) into calm, 1px hairline-separated planes that fill the full window inside Apple HIG safe margins. Removed redundant page headers, repeated metrics, nested boxes, and truncated subscription labels; moved the 5-tab Liquid Glass rail into the native macOS unified toolbar so dragging across tabs switches pages smoothly without moving the window; added restrained porcelain-inspired phrases such as "Measured to the rim, quiet till reset" while keeping controls and numbers plain.
2. **Plugin-free Antigravity on Mac with desktop and CLI merge** Reads local Antigravity Gemini and Claude/GPT 5-hour and 7-day quotas directly on your Mac with zero external plugins, merges desktop and CLI conversations by session ID without duplicates, and mirrors quota snapshots into the app container to fix intermittent sandbox folder permission errors.
3. **Automatic reset sync and Personal Agent bridge** Added an Agent Hub that deduplicates and syncs upcoming quota resets automatically to Things 3, Apple Reminders, or Calendar. Exports sanitized live coding progress and reset times locally and registers native macOS Shortcuts actions so personal bots and assistants can answer what your coding agents are doing right now.
4. **Menu bar compact vessel, refactored popover, and water feedback** Auto-collapses the menu bar item into a 22pt vessel after 30 seconds idle (waking immediately for new tasks or approval waits) with compact, expanded, and hidden modes; rebuilt the popover into one calm quota list with exact reset times, one-click refresh, and bot status copy; added optional natural water sound cues for completion, approvals, and refills alongside subtle water-ripple motion.
5. **Activity, Accounts, and Ledger upgrades** Unified live and recent turns into a 40/60 master-detail Activity view with 30-minute pulse dots and one-click host switching; added 5-hour and 7-day timeline bars with pending-refresh states in Accounts; embedded a navigable 6-week calendar with inline editing in Ledger and click-to-cycle everyday comparisons beneath totals.
6. **Simpler Share Studio and unified cards** Reduced GitHub Profile Cards and Monthly/Yearly Reports to five plain controls (period, chart style, language, optional estimated cost, and copy/auto-publish) with instant light and dark previews; unified all edit sheets and iPhone settings screens into clean modern cards.
7. **Streamlined modules and cleaner menus** Removed low-value clutter including phone push, automation plugins, availability calendar, AI bill organizer, legacy accent pickers, and getting-started guide, plus early web prototype leftovers; consolidated privacy notices, sync folders, pricing catalog, and modules into the macOS Help menu.
8. **Redesigned website and launch film** Rebuilt the website with generous whitespace, an interactive three-state porcelain motion stage, and the same draggable Liquid Glass sliders as the Mac app, accompanied by a new 17.5-second launch film and refreshed bilingual READMEs.
9. **Other fixes and performance improvements** Calibrated Liquid Glass sliders to stay strictly inside track bounds without horizontal protrusion; filtered expired reset timestamps across Overview, Accounts, and sync targets; fixed opening the main window from menu-bar-only mode, single-service ledger bar width, and false bridge format warnings; eliminated regex recompilation overhead to keep idle background CPU under 1%.

#### 更新日志

1. **全五页扁平满屏重塑与原生工具栏滑块** 将概览、活动、账号、分享与账本统一重塑为 1 到 2 层 1px 细线平面结构，在安全边距内完整铺满窗口；去掉重复页头、重复数字、嵌套卡片与服务名截断，将顶部 5 项液态玻璃导航迁入原生 macOS 统一工具栏，左右拖动只切页不再误移窗口，并在概览与待机语融入「满盏有数，静候回流」等克制瓷韵（按钮与数值保持白话直白）。
2. **Mac 版 Antigravity 免插件直读与双端合并** 无需安装任何外部插件，本机直读 Antigravity 的 Gemini 与 Claude/GPT 5 小时及 7 天双窗额度；桌面端与 CLI 会话按 ID 自动合并去重；将额度快照双写进应用自有沙盒容器，根治沙盒偶发目录权限报错导致的额度与重置时间消失。
3. **重置自动同步与个人 Agent 联动** 新增 Agent 联动面板，发现新重置时刻时自动去重写入 Things 3、Apple 提醒事项或系统日历；本地原子导出脱敏后的实时编码进度与重置表，并注册原生 macOS 快捷指令动作，让个人 Bot 或助手随时知道各编程工具正卡在哪一步。
4. **菜单栏小盏收拢、弹窗重构与水意象反馈** 菜单栏空闲 30 秒自动收成 22pt 小盏（新任务或待审批即时唤回），支持小盏、展开、隐藏三档切换；弹窗重构为单层清朗额度列表，去掉空任务占位框与零用量噪声，支持一键刷新与复制进度给 Bot；加入可试听关闭的完成、审批与回满三段真实水声及水纹涟漪反馈。
5. **活动、账号与账本核心体验升级** 活动页合并进行中与历史会话为 40/60 主从视图，附 30 分钟点阵与一键切回宿主窗口；账号页新增 5 小时与 7 天进度时间轴及过期「待更新」虚线态；账本页内嵌可翻月 6 周月历并支持行内编辑，总量下方支持点按切换「生活换算」。
6. **更直白的分享工作室与统一卡片表单** 将 GitHub 主页卡片与月报年报精简到五个直白选项（统计周期、每日图表、语言、估算金额开关、复制保存与自动发布），配实时浅深预览；全部编辑弹窗与 iPhone 设置内页统一为现代卡片样式。
7. **功能瘦身与菜单收敛** 砍掉手机推送、自动化插件、算力日历、AI 组织账单、使用指南、旧强调色选择等低频冗余模块及早期原型残留代码；将隐私声明、同步文件夹、价格目录与功能模块收进顶部「帮助」菜单。
8. **官网与宣传片焕新** 零遗留重写极简官网，加入带实时菜单栏胶囊的三态放射动效舞台与全站可拖拽液态玻璃滑块，并制作全新 17.5 秒宣传短片与双语首页。
9. **其他修复与性能优化** 收紧全端液态玻璃滑块边界与缩放，左右拖动不再凸出轨道；全链路过滤已过期重置时间；修复仅菜单栏运行时主窗口打不开、单服务支出条偏短与桥接配额快照误报；消除高频正则重编译开销，将常驻后台 CPU 占用控制在 1% 以内。

---

**Fill is free. 盏可免费使用。**

```sh
brew install --cask runezyq/tap/fill
```

## 盏 · Fill 1.0.3（Build 50） · 2026-12-23

### V1.0.3 Still

<img src="https://raw.githubusercontent.com/Runezyq/fill/main/site/assets/app-icon.png" width="72" height="72" alt="盏 · Fill">

#### Changelog

1. **Mac workspace** Replaced the fixed sidebar with a centered top bar and unified overview cards. Removed decorative top-bar logos and non-interactive pill labels; harmonized the dark and light palettes with wider safe margins around every view.
2. **First launch and language** Added a Hello welcome flow that defaults to your system language and walks through connecting local agents and picking modules. Switching between Simplified Chinese and English now applies immediately without restarting.
3. **Project usage** Added Project Usage in Overview to group loaded local token usage by working directory across Codex, Claude Code, and Antigravity, while keeping unattributed records separate.
4. **Sharing themes** Updated Share Studio vertical cards to Rice Paper, Obsidian, and Cyanotype while keeping GitHub profile card palettes independent.
5. **Mac installer** Added a monochrome DMG backdrop and an interactive drag-to-Applications installer app that replaces an existing copy atomically and moves the previous version to Trash.
6. **Memory and background usage** Closing the main window now unmounts the window views and clears transient caches, leaving only the menu bar process running; coalesced background maintenance timers to reduce idle wakeups.
7. **Other fixes and performance improvements** Default onboarding and monitoring focus on Codex, Antigravity, and Claude Code while keeping existing records and external bridges intact; fixed button contrast on dark and light appearances; aligned the in-app water mark with the app icon.

#### 更新日志

1. **Mac 界面** 用居中顶栏与统一概览卡片替代固定侧栏。去掉顶栏装饰图标和所有无功能的胶囊样式，重新调和深浅色板，并拉足各页面四周的安全边距。
2. **首次欢迎与语言** 新增「你好 / Hello」首次打开引导，默认识别系统语言，依次完成接入本机 Agent 与勾选功能模块。简体中文与英文切换改为即时生效，不再要求重启应用。
3. **项目用量** 在概览新增「项目用量」，按工作目录汇总本机已加载的 Codex、Claude Code 与 Antigravity 用量，未归属记录单独列出。
4. **分享主题** 分享工作室竖版卡片更新为宣纸、曜石与蓝晒三套配色，GitHub 主页卡片配色保持独立。
5. **Mac 安装器** 新增单色 DMG 舞台背景与交互式拖拽安装器，支持原子替换旧版本并将旧副本移入废纸篓。
6. **内存与后台占用** 关闭主窗口后立即卸载窗口视图并清理瞬态缓存，仅保留轻量菜单栏进程；合并后台维护定时器，减少空闲唤醒。
7. **其他修复与性能优化** 默认引导与监测聚焦 Codex、Antigravity 与 Claude Code，保留已有记录和第三方接入；修复深浅外观下的按钮对比度问题；统一应用内水位标与外部应用图标。

---

**Fill is free. 盏可免费使用。**

```sh
brew install --cask runezyq/tap/fill
```

## 盏 · Fill 1.0.2（Build 34） · 2026-12-22

### V1.0.2 Tide

<img src="https://raw.githubusercontent.com/Runezyq/fill/main/site/assets/app-icon.png" width="72" height="72" alt="盏 · Fill">

#### Changelog

1. **Accounts** See the email and plan reported by the local helper. When the plan is missing, Fill leaves it unknown.
2. **Quota readings** Overview, Accounts and Mac widgets use the same water level. After a reset, Fill marks the reading as pending and waits for fresh data before recommending a switch.
3. **Menu bar** Turn on “Show only agent activity” to hide switch times, quotas and usage alerts. Click to see details. System notifications stay as configured.
4. **Activity** The current task comes first. Each column shows 30 seconds of activity over the last half hour. Hover to see the event count.
5. **Profile cards** Fill looks for the signed-in GitHub CLI user’s writable public profile repository. Review all four files before approving automatic updates.
6. **Sharing** Profile cards and reports share a fixed export toolbar. Preview phone layouts and compare tools on one scale. Monthly and yearly reports pair totals with trends and follow the Mac’s appearance by default.
7. **Layout** The main views align at every window width. Hover over a day to read its agent and usage above the chart. Usage and alerts moved to General. The title bar search, shortcut and in-app backup center are gone. Existing ledgers and backups are retained.
8. **Other fixes and performance improvements** Removed duplicate menu bar symbols and corrected rounded report percentages. Opening Accounts leaves a disabled helper off. Card refreshes skip the Git object directory.

#### 更新日志

1. **账号** 显示本机助手读到的邮箱和套餐，没有套餐信息时保留未知状态。
2. **额度** 概览、账号和 Mac 小组件统一用水位表示余量。重置后，账号页标明「待更新」，拿到新读数前暂停相关切换建议。
3. **菜单栏** 打开「只显示 Agent 活动」后，隐藏切换时间、额度和用量提醒。点按仍能查看详情，系统通知设置不变。
4. **活动** 当前任务放在最前。点阵图按 30 秒一列展示最近 30 分钟的活动，悬停可查看记录数。
5. **主页卡片** 自动查找 GitHub CLI 当前账号可写的同名公开仓库。首次开启自动更新前，先预览并确认四份文件。
6. **分享** 主页卡片与战报共用固定的导出栏。可预览手机布局、按同一刻度比较各工具用量。月报与年报把总量和趋势放在一起，默认跟随 Mac 深浅外观。
7. **布局** 各主页面的边距随窗口宽度一起变化。悬停在某一天，图表上方显示工具和用量。「用量与提醒」并入通用设置。移除标题栏搜索、快捷键和应用内备份中心，保留已有账本与备份。
8. **其他修复与性能优化** 去掉菜单栏重复的箭头和加号，修正战报占比舍入。打开账号页不再重启已关闭的助手。刷新卡片时跳过 Git 对象目录。

---

**Fill is free. 盏可免费使用。**

```sh
brew install --cask runezyq/tap/fill
```

## 盏 · Fill 1.0.1（Build 31） · 2026-12-21

### V1.0.1 Ripple

<img src="https://raw.githubusercontent.com/Runezyq/fill/main/site/assets/app-icon.png" width="72" height="72" alt="盏 · Fill">

#### Changelog

1. **Mac controls** In light mode, the selected sidebar item uses black text on translucent glass; drag between time ranges, reports or settings tabs while the labels stay still.
2. **Usage overview** Click a tool to filter the chart without shifting nearby bubbles; the 90-day trend fits in a standard window.
3. **First connection** Start with one tool; Fill distinguishes an empty folder from a source it can read only in part.
4. **Usage details** Open Sources in Overview to compare local and synced usage, check which tokens have prices and see when each quota window was last reported and when it resets.
5. **Accounts and calendar** The accounts page shows five-hour and weekly balances side by side; the calendar counts down only to reported resets in the future.
6. **GitHub profile cards** The totals card breaks down usage by tool; the daily card shows peak usage and active days; preview at phone width and copy Markdown for one or both cards.
7. **Ledger recovery** Review changes to monthly fees by currency, renewal dates, accounts and local connections before restoring; if the ledger changes, refresh the comparison first.
8. **Ledger cleanup** Removed quick usage logging, break-even estimates and simulated plan comparisons; saved notes remain readable and no longer drive token or cost estimates.
9. **Other fixes and performance improvements** Exported monthly reports stay legible in dark mode; returning to a report keeps the selected month; hidden sharing previews pause updates.

#### 更新日志

1. **Mac 界面** 浅色模式下，侧栏选中项采用黑字和半透明玻璃底；拖动滑块切换时段、战报或设置时，文字保持原位。
2. **用量概览** 点击工具筛选走势时，旁边的圆球保持原位；常规窗口可一次看完 90 天的趋势。
3. **首次接入** 可以先连接一个工具；区分目录为空和只能读取部分记录的情况。
4. **读数来源** 在概览里点「读数来源」，可对照本机与其他设备的用量，查看哪些 Token 有价格，以及各额度窗口的上报时间和重置时间。
5. **账号与日历** 账号页并排显示 5 小时和周剩余额度；日历只对已上报且尚未到来的重置时间倒计时。
6. **GitHub 主页卡片** 总量卡按工具列出用量；每日卡标出单日峰值和活跃天数；可按手机宽度预览，复制单张或双张卡片的 Markdown。
7. **账本恢复** 恢复前可按币种核对月费变化，查看续费日、账号和本机连接的差异；账本有变动时，先刷新对比再恢复。
8. **账本精简** 移除快捷记次、会员回本估算和模拟比价；旧手记仍可查看，手记次数不再用于推算 Token 和费用。
9. **其他修复与性能优化** 深色模式下导出的月报文字更清晰；切回战报会保留选中的月份；离开分享页后暂停预览刷新。

---

**Fill is free. 盏可免费使用。**

```sh
brew install --cask runezyq/tap/fill
```

## 盏 · Fill 1.0.0（Build 23） · 2026-12-20

- 盏里的水表示当前剩余额度。菜单栏可以看任务进度，订阅和 API 用量分别显示。
- Antigravity 分开显示 Gemini 与 Claude / GPT 的 5 小时和周额度。读取失败保留上次读数、时间与原因。
- 在概览切换 Token 与 API 等值，按 7、30、90 天查看。实付和估算各自记录。
- 应用、官网、检查更新、安装包和 Homebrew 迁入同一发布渠道。旧版用户请先看[迁移说明](docs/MIGRATION.md)。
- Mac 版需 Apple 芯片及 macOS 14 或以上。本次发行使用本机临时签名，未经 Apple 公证。

<details>
<summary>开发预览与旧版记录</summary>

## 统一版 1.0.0（Build 22）源码预览 · 2026-12-20

- 更名为「盏 · Fill」。用水位表达剩余额度，待命时在菜单栏看余量，任务运行时显示对应工具标识。无法确认的数据用短横线表示。
- Mac 和 iPhone 共用单色水盏图标。运行任务时仍可使用对应工具的标志，菜单栏保持单色。
- 官网新增玻璃导航和可操作的菜单栏预览，改进键盘、深色、减少动态效果和窄屏体验。
- 此次没有更换下载页的发行包。切换到新标识前，请阅读[迁移与回退](docs/MIGRATION.md)。

## 统一版 1.0.0（Build 20）源码预览 · 2026-12-20

- 官网可操作示例菜单栏、用量概览和额度面板，并预览中英文深浅卡片。还可以分别输入普通输入、缓存输入和输出的用量与价格来试算费用。网页不读取本机记录。
- 统一官网、项目和安装链接。应用、扩展、后台助手和 CloudKit 使用新的标识。升级前请看[迁移与回退](docs/MIGRATION.md)。原安装包仍保留，源码版本单独编号。
- Mac 概览可切换 Token 和 API 等值，按 7 天、30 天或 90 天查看。圆球大小跟随所选指标变化，缺少单价或明细的来源会单独说明。API 等值不计入实付。
- 改善侧栏切页、返回分享和连续折返时的卡顿。修复从「使用指南」跳转失效和「关于」遮住其他页面的问题。关闭模块时停止相关页面任务。切换时保留页面位置，系统选择「减少动态效果」时取消位移。
- 分享卡片、月度与年度战报共用固定位置的切换栏。快捷搜索可用方向键、回车和 Esc。日明细也可以用 Esc 关闭。
- 当前下载和 Homebrew 仍使用 v1.1.2beta3（Build 13），未替换安装包。

## 统一版 1.0.0（Build 19）本地构建 · 2026-12-20

- 「分享」首屏并排显示用量与每日趋势。六套主题都有深浅两版，可放大预览。选择自动发布后，先核对四张图片、目标分支和公开字段。
- 远端核验通过后才启用定时更新。已有改动、分支不符和本地提交未同步时停止。仅提交确认过的文件。旧版定时授权需要重新确认。
- 延续 Build 18 的 Antigravity 四档读数、失败原因与上次成功时间，以及独立的 Codex 应用和菜单栏图标选择。
- 本条记录源码变化，线上版本以实际发布资产为准。

## v1.1.2beta3（Build 13）— 2026-12-15

### 额度真可用恢复提醒、后台定时推送卡片、第三方花费优先与自定义币种

- **Codex 额度恢复提醒改为「真正可用才通知」**：`CodexQuotaResetReminderStore` 与 `QuotaUsabilityResolver` 收紧恢复裁决，仅当实际处于阻塞受限态且所有阻塞窗口（含 5h 与 7d 周额度）都恢复可用时才触发提醒，彻底杜绝周额度耗尽期间误报「5 小时限额已重置」；新增 45 秒时钟偏移宽容与自动历史通知清理。
- **GitHub 主页卡片支持纯后台定时自动发布**：新增 `BackgroundMaintenanceCoordinator` 独立协调器，主窗口关闭仅驻留菜单栏时（及系统唤醒后）照常按设定的时间间隔自动检查并上传 GitHub 卡片，无需手动打开主界面。
- **第三方 Agent「今日花费优先」与多来源模型计价**：实时进度、概览与设置页优先展示「今日花费」而非原始调用数；内置常见模型价格表（DeepSeek / OpenAI / Anthropic / Gemini / Qwen / MiniMax / Kimi / GLM），支持手动自定义或一键生成提示词由 AI 自动写入价格配置。
- **自定义显示币种 & GitHub 卡片独立币种选择**：应用默认显示币种聚焦「人民币 ¥ / 美元 \$ / 自定义」，继续通过 Frankfurter (ECB) 接口自动刷新参考汇率并支持任意自定义币种；GitHub 主页卡片的等价 API 价值新增独立币种选择（跟随应用 / 人民币 ¥ / 美元 \$ / 自定义）。
- **关于页极简外链、侧栏应用图标与 DeepSeek Harness 稳定重连**：关于页仅保留官方 GitHub 仓库入口；侧栏左上角切换为真实应用图标；修复 DeepSeek Harness 等本地目录 Agent 重装/重启后安全域书签失效导致消失的问题（支持默认目录自动发现与失活回退）。
- **验证**：`FillCore` 245 项与全部 5 套原生测试（共 **370 项**）全部通过。

## v1.1.2beta2（Build 12）— 2026-12-13

### 修复 Codex 5h/7d 额度读数过早灰掉与日志监听遗漏

- **修复 Codex 5 小时 / 7 天额度环与菜单栏弹窗过早变灰**：实时进度页（`CodexDashboard`）与菜单栏灵动胶囊弹窗现统一以 `resetsAt` 判断 5h / 7d 窗口活跃状态（与概览页口径一致），不再在 Codex 任务结束满 5 分钟后误灰为「上次 XX%」，在窗口真正重置前持续展示活跃额度与重置倒计时。
- **Codex 日志单行上限提升与按日目录实时监听**：`CodexLogReader` 单行解析上限从 256 KB 提升至 **1 MB**（防止大上下文工具回执行被截断），并将当天本地 / UTC 的 `~/.codex/sessions/YYYY/MM/DD` 子目录纳入 macOS `kqueue` 监听目标，确保新会话和进度变更第一时间刷新。
- **验证**：`FillCore` 全部 **240 项**单元测试通过。

## v1.1.2beta1（Build 11）— 2026-12-13

### 架构级流畅度、第三方 Agent 一等支持与双窗口智能提醒

- **AppKit 单页隔离容器（`MacPageContainer`）与 120Hz 原生切页**：每个页面独立托管 `NSHostingController` / `AttributeGraph`，隐藏页离树即暂停定时刷新与布局计算；切页动效由 120Hz 原生 Core Animation 驱动，彻底消除切页卡顿。
- **恢复 macOS 原生 Liquid Glass 动效 & 侧栏精简**：重构 `CohesiveSegmentedBar` 与侧栏选中滑轨，窗口标题栏与画布背景无缝融合；侧栏收敛为「监测 / 分享 / 账本 / 偏好」，并将月度账单与费用对比整合为「订阅账本」。
- **第三方 Agent 一等支持与自定义简称**：
  - 自动发现 `~/.fill/agent-bridge/<agent-id>.json`（协议见 `docs/AGENT-BRIDGE.md`），设置页内置「一键复制接入提示词」，优先以本机只读方式零 Token 消耗完成接入。
  - 新增 **DeepSeek Harness**、**MiniMax**、**OpenCode** 等本地目录只读解析；接入后在「设置 → 显示的 Agent」独立开关，并与内置 5 源一致进入实时进度、菜单栏胶囊与 GitHub 主页卡片。
  - 支持自定义任意内置或第三方 Agent 的显示名称与菜单栏简称（如 `DSH`、`OC`）。
- **全中文额度口径、Antigravity 双池配额与双窗口真实可用裁决（`QuotaUsabilityResolver`）**：
  - 统一中文化展示 5 小时 / 7 天剩余额度，概览页 Codex 与 Antigravity 多卡等高对齐；独立解析 Antigravity `Gemini` 与 `Claude / GPT` 双池配额。
  - 修复周额度已耗尽却误报 5 小时重置的问题：仅在所有受限窗口恢复、Agent 真正可用时触发恢复通知。
- **菜单栏灵动胶囊、热力图与 GitHub 卡片升级**：
  - 修复菜单栏胶囊双边框叠影，新增「空闲时自动隐藏」开关（空闲 30 秒自动隐藏，新任务/待审批立即显示），支持第三方 Agent 完成闪烁。
  - 修复近 12 周热力图与 24 小时高峰分布快速滑动悬停跳动；GitHub 主页卡片支持第三方 Agent、后台异步渲染与加宽名称列；设置页双栏重新对齐并补充语言切换重启提示。
  - 开启二进制 `.strings` 输出与本地化查表缓存，后台异步合并同步账本；`FillCore` 单元测试扩充至 **239 项**。

## v1.1.1（Build 10）— 2026-12-07

### 视觉、动效与性能大升级

- **macOS 26/27 Liquid Glass 视觉与 WindowServer 级零耗动效**：
  - 全面重调全应用物理弹簧曲线（`pageSpring` / `selectionSpring` / `interactiveSpring` / `pressSpring`），新增方向感知的液态切页转场、侧栏原生滑移高亮、卡片高光描边与悬停微浮、双弧环首次舒展扫描。
  - 呼吸状态点与多柱音波采用独立 `CALayer` 的 `CABasicAnimation`（直接在 WindowServer GPU 合成器运行，主线程 0 唤醒、稳态 CPU **0.0%–0.1%**），彻底消除高刷屏下的主线程布局循环卡顿；macOS 主场景改为严格单实例 `Window`，杜绝主窗口双开。
- **概览页重构：多智能体等权展示 + 1:1 正方形 12 周消耗热力图**：
  - 按用户在设置中勾选的全部智能体（Codex / Antigravity / Claude Code / Gemini CLI / Cursor）生成等权重 Bento 网格；Codex 5h 与 7d 剩余平起平坐大字号呈现，内置 5h/7d 不对称双弧环。
  - **近 12 周消耗热力图与 24 小时高峰时段分布直接进驻概览页**：采用单次 GPU `Canvas` 绘制严格 **1:1 正方形**贡献格（GitHub / Codex 同款比例）与后台异步缓存，宽屏下与 24 小时高峰图并排对齐，支持鼠标悬停任意日期格与柱条浮现详细消耗与触顶读数。
- **菜单栏胶囊多任务独立分格 & 原生字号精简弹窗**：
  - 支持最多 **4 个并发独立任务分格**（例如 2 个 Codex + 1 个 Antigravity 同时展示为 3 格），每格清晰标明 `Agent 简写·极简阶段`（如 `Codex·命令 | Codex·审批 | AGY·工具`）。
  - 点击展开弹窗全面对齐 macOS 原生标准语义字号（`.headline` / `.body` / `.callout` / `.subheadline` / `.caption`）与原生宽度（`340pt`），砍掉冗长步骤流水账，置顶醒目展示待审批 / 管理员权限申请卡片，点击任一任务一键切回对应宿主应用。
- **全源审批 / 管理员提权系统通知直达宿主应用**：
  - 监测到任意 Agent 等待审批、请求管理员权限/系统解锁（如 `sudo` / 密码 / Touch ID / Apple Watch）或等待确认时，息屏静默守护下立即弹出 macOS 系统通知（宿主已在前台时不打扰）；点击通知直接拉起并聚焦对应宿主应用窗口。
- **GitHub 主页卡片支持自定义定时自动同步间隔**：
  - 可自由选择每 30 分钟 / 1 小时 / 3 小时 / 6 小时 / 12 小时 / 每天一次，或按 15 分钟步进自定义（15 分钟–7 天），始终原地覆盖 4 张 SVG 与单设备 JSONL 账本，无数据变化时不产生空提交。

## v1.1.0（Build 8）— 2026-12-07

### 新增与增强

- **Claude Code 与 Gemini CLI 本地日志全量 Token 自动统计（四源全自动）**：
  - `ClaudeCodeLogReader` 现支持带文件指纹缓存的流式全量扫描 `~/.claude/projects/`（含子代理日志），按 `message.id` / `requestId` 去重避免流式多行重复累计，按本地时区日界精准汇总 `input` / `cache_creation` / `cache_read` / `output` Token 并自动计入等价 API 价值。
  - `GeminiCLILogReader` 现支持增量扫描 `~/.gemini/tmp/*/chats/*.json`，提取每轮 `input` / `cached` / `output` / `thoughts` / `tool` Token 与模型名，自动汇入 GitHub 主页每日双卡片与多设备 JSONL 账本。
  - macOS App Sandbox 精确增补 `/.claude/projects/` 与 `/.gemini/tmp/` 只读放行（绝不访问认证、凭据或配置文件），安装后即可自动发现，无需手动配置目录。
- **支持 Homebrew Cask 一行安装**：
  - 发布官方 Homebrew Tap，macOS 开发者可直接通过 `brew install --cask runezyq/tap/fill` 一键安装与更新。

## v1.0.1（Build 7）— 2026-12-07

### 新增与修复

- **首次启动三步新手引导**：macOS 与 iOS 均可在启动时通过原生三步向导完成「语言与默认币种确认 → 本地 Agent 与工作空间选择 → 就绪总览」，并支持一键开启分步交互引导；随时可在「设置 → 重开新手引导」重新打开。静默后台自启（`--background`）保持不弹窗。
- **启动自动读取系统语言与默认币种**：首次启动自动读取系统语言和系统货币（支持 `CNY` / `USD` / `JPY`）；若读取不到或暂不支持，自动按语言降级为「简体中文 + 人民币」或「English + USD」。设置页外观卡片常驻默认显示币种切换。
- **修复 Antigravity Token 统计偏低（1%）的问题**：
  - `AntigravityLogReader` 与 `fill-quota` 插件（v1.1.0）现将 `cache_read_tokens` 纳入总 Token 口径（与 Codex 保持一致），并增量扫描全部历史会话按本地时区生成每日明细。
  - 修复 GitHub 主页卡片聚合器此前仅读取单日数据、缓存输入计价偏差的问题；`GitHubCardLedger.upsert` 按来源合并，回填 Antigravity 历史数据时不再影响同日 Codex 历史记录。
  - 自动过滤过期超过 12 小时或陈旧超过 48 小时的 5h/7d 采样，看板与菜单栏胶囊优雅回退展示实时 Token 消耗。

## v1.0.0（Build 1）— 2026-12-06（首个开源正式版）

Fill（额度终端）首个开源正式版发布，面向 Apple Silicon（`arm64`）macOS 14+，纯本地只读、零对话上传。

### 核心功能

- **五源 AI 编程助手实时进度与菜单栏灵动胶囊**：原生只读监测 Antigravity / Codex / Claude Code / Gemini CLI / Cursor 活跃阶段与并行任务数，支持默认不常驻 Dock 栏、原生 `SMAppService` 静默开机自启与息屏静默通知。
- **5h / 7d 双弧额度环与提醒**：外弧 5 小时窗口、内弧 7 天窗口，配套桌面双弧小组件、低位提醒（20% / 10%）、窗口重置防浪费提醒、今日 / 近 7 天时间轴与一次性恢复通知。
- **GitHub 主页每日 Token 双卡片（默认关闭）**：纯本地静态渲染 `500×312` 等高浅/深色 SVG，支持自选展示 Agent、自动隐藏 0 消耗工具、自定义 7–180 天范围、4 套明暗配色、柱状图/热力格双样式、隐藏等价金额改显连续活跃天数（Streak）、中/英文卡片输出与设置页实时预览；底层按日幂等写入本地 JSONL 账本，走本机 SSH Key / Git 凭据助手推送，绝不接触凭据、绝不 force push。
- **一键导出 `@2x` 高清 PNG 分享图 & Git 只读连通诊断**：无需配置 Git 仓库也能复制或保存高清 Retina 分享图；绑定仓库后支持只读「测试连接」一键排查 `.git`、`origin` 与本机认证状态。
- **原生苹果风中/英双语界面**：内置 Apple String Catalog，支持跟随系统语言或在设置页实时切换「简体中文 / English」，配套双语 README、构建文档与 GitHub Pages 官网。
- **多币种订阅账本与备份恢复中心**：支持 CNY / USD / JPY 自动参考汇率换算、月度账单、自动本机快照、恢复前预览、JSON 迁移与共享文件夹同步。

</details>
