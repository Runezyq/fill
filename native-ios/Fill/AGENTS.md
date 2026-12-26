# Fill 原生界面与性能约定（Mac / iOS）

修改 `native-ios/Fill/` 下界面、动效、导航或内存逻辑时生效。

## Mac 导航与零无功能按键铁律

- 顶栏通过 `.ignoresSafeArea(.container, edges: .top)` 与 `fullSizeContentView` 对齐红黄绿交通灯中心线（左留 `90pt` 避让交通灯、右留 `30pt` 安全边距），仅保留居中功能标签与右侧真正可点的操作（待审批时才显示的 `去审批` 与 `设置` 按钮），不放角落装饰 Logo 按钮，也不放无功能的顶部状态胶囊；全应用所有非可点标签（来源数、状态说明、步数、计时、下界标注、同比变化）一律采用安静纯文字，禁用假胶囊/假按键样式。
- 概览「算力水位」主角卡内的动态水位标 100% 复用外部正式应用图标 `QuotaLedgerIcon.icon` / `FillMark(remaining:)`（滴水入盏 + 动态水面 + 底座，严禁手绘替代杯型）。

## 安全边界与色板

- 全端采用低饱和和谐石板/暖石纸色板（深色丝绒午夜石板 `#161922` + 阶梯卡片 + `0.65pt` 微描边，浅色暖石纸 `#F5F5F2` + 柔和投影白卡，无青绿偏色），数据强调色统一限定在同明度低饱和矿物色（矿物蓝 `studioSky`、暖砂金 `studioAmber`、苔藓绿 `studioSage`、中性石板雾 `studioLilac`），严禁高饱和撞色；所有内容页必须保证左右 `34–44pt`、顶部 `22pt`、底部 `44pt` 安全边界（最小窗口 `860×620`）。
- 概览直接进入 3 卡等高 Bento 布局（不叠重复大页眉），实时剩余额度 Bento 卡排在首屏第一顺位，用量区收进统一 `ReadingSurface` 卡片；其他页面抬头与空态使用校准过的原生 SF Symbols 柔和圆角徽章，不用粗糙手绘线框。
- Token 用量区右侧采用 `rankedSourceAllocation` 单色比例排行矩阵（禁用 3D 肥皂泡球云与同屏重复拆解栏，禁止 `.rounded` 圆体与推偏左对齐的大号 `≥` 前缀）。设置页与账本页主表单版心收敛至 `760–820pt` 居中，避免超宽横向视线断层。

## 已知渲染坑与验收要求

- Mac 按钮（`ContinuumGlassButtonStyle`）不再叠加 `.buttonStyle(.glass)` 与 `.tint(Color.primary)`（macOS 26 下在深浅色或离屏渲染会导致黑字黑底/白字白底对比度失真），统一使用自绘高对比实心胶囊（主操作）与低透明细描边雾面胶囊（次操作）。
- 验收时必须真实渲染并逐张检查深浅色及最小宽度截图，不能凭代码推断效果。

## Mac 内存纪律

- 主窗口关闭即通过 `MainWindowMemoryGate` 卸载 `RootView`，触发 `MacPageContainerViewController.releaseAllPages()`（隐藏页缓存上限 1 页、15 秒回收）、清理 `ActivityHeatmapCache` / `RecentUsageStore` 瞬态缓存与 `URLCache`（2 MB 内存 / 8 MB 磁盘上限）并调用 `malloc_zone_pressure_relief` 归还空闲页；后台维护定时器合并至 120–300 秒。
- 已否决方案：不为了省内存重写成 Rust，也不引入 Electron。
