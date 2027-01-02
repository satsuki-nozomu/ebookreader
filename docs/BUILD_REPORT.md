# みゃー姉 v1.4.1 构建报告

构建日期：2027-01-02（v1.4.1 当前交付值）；以下 v1.4.0 修订记录保留为历史归档
工程：`D:\work\ebookreader`（工程名 `ebookreader`，模块 `entry`）
包名：`com.example.ebookreader`
版本：`versionName=1.4.1`，`versionCode=1000403`

## v1.4.1 当前构建（2027-01-02）

- 交付范围：行间图片与图片式注标、方向锁定与点击分区手势、200ms 整页平移、旧动画设置一次性迁移，以及《食用指北》v1.4.1。
- 手册生成：`tools/make_manual_epub.py` 重建 rawfile，`310,754` 字节，SHA-256 `da5badb47bd4593f79f75a5e29b684ecccedff69f2eb108dbabd6a4c880b2d55`；实际解析 10 章、198 个内容块、3 条弹注、3 个 ruby、2 张图片（含一处真实行内小图示例）、9 个顶层 TOC 项。
- 测试：15 个 Node 测试文件全部 exit 0；其中手册 33 项、解析器 13 项、手势 6 项、图片尺寸 5 项、分页 16 项；用户提供的 EPUB 图片式脚注集成测试通过。
- clean build：`BUILD SUCCESSFUL in 29 s 134 ms`，0 ArkTS error；`verify_hap.py` **32/32 PASS**。
- 最终 HAP：`2,881,233` 字节，SHA-256 `32c4dc4b7b61c4bccfae1b963c9eb0b32a3e6879816ac0773c1cba0015f50c9c`；版本 `1.4.1` / `1000403`。

## 0. 2026-12-26 修订

针对用户实际使用反馈，修正后再次 clean build：

- 阅读进度改为保存稳定的逻辑字符锚点 `layoutAnchor`，并用 `locationAtAbsolute` 换算出精确块索引/块内原始偏移；不再把重排后页面的起始边界当作进度保存。
- 竖屏/横屏/分屏重排时 `layoutAnchor` 只在显式导航时更新；连续 `onAreaChange` 回调复用同一锚点，避免按新页起点逐步回漂跳页。页面刷新后进度恢复仍按该锚点找页。
- 分页行容量扣除段落首行缩进（2 全角空格）与列表首行“• ”前缀占用的 2 个字符宽度，首行与后续行的实际换行一致，页面内容可填到行末，避免因首行多折一行造成页尾空缺或溢出。
- 手势改为区域判定：滑动起点仅在右 1/3 且向左滑 → 下一页，起点仅在左 1/3 且向右滑 → 上一页；中间 1/3 只用于单击切换全屏工具栏，边缘滑动/中间点击不再互相误触；门槛仍按低/中/高 96/64/36vp。
- 设置页“阅读背景音乐”卡片新增“导入 BGM 音频”入口（系统文件选择器 → 沙箱），显示已导入数量并给出支持格式和后台暂停策略说明。
- 定向复核：`buildTextLineSlices(text,16,14)` 的首行切片为 14 字，后续 16 字；固定锚点在 360×610 → 640×360 → 360×610 → 840×480 → 360×610 多次重排后始终落在包含该锚点的页面；全部 13 个 Node 测试脚本 exit 0。

### 2026-12-26 第二次修订（书架进度刷新、中间全屏手势）

- **书架进度不刷新根因**：`Index.ets` 的 Grid/List `ForEach` key 只有 `book.id`。Reader/AppService 原地修改同一个 Book 对象的 `progress`，ArkUI V1 遇到未变化的 key 会复用旧卡片，所以进度文字/进度条要等应用重启重新构建后才变。修复：`bookRenderKey(book)` 把 progress、lastOpenedAt、updatedAt、title、author、group 纳入 key；`onPageShow` 的 reload 后进度变化会立即重建卡片。
- **中间单击全屏**：保留原 `.onClick`，并增加 Scroll 的并行 `TapGesture`（通过 `GestureGroup(GestureMode.Parallel, ...)`），用 `FingerInfo.localX/localY` 判断中间 1/3；两条路径共用一个 220ms 防抖，单击只切一次工具栏；单击不再限制纵向 12%–88% 的区域。另增加中心区域竖向滑动回退：下滑隐藏上下工具栏，上滑显示。
- **残留选区清理**：文本选区 `selBlockIndex` 旧代码在翻页/重排后可能长期为非负，进而永久拦截全屏点击和竖向手势。新增 `clearTextSelection()`，在 `rebuildPagesAtChar()`（覆盖初始化、重排、跳转）与 `turnToPage()` 中清空；中间点击/竖向手势遇到残留选区先清除一次。
- 回归：全部 13 个 Node 测试 exit 0；clean build `BUILD SUCCESSFUL in 34 s 123 ms`、0 error、254 ArkTS warning；verify 32/32；最终 HAP 2,855,736 字节、SHA-256 `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659`。

### 2026-12-26 第三次修订（手势互斥、去白边、全屏进度条、填满页末行）

- **滑动与工具栏显隐互斥**：新增 `lastPageTurnAt`；扫码翻页后 350ms 内忽略点击/竖向显隐，竖向显隐后 350ms 内忽略翻页；原来点击/竖向显隐使用 220ms 同路径防抖。一次手势只能产生翻页或显隐之一。
- **白边**：Reader 进入/主题变化/onPageShow 时通过 `window.getLastWindow(...).setWindowSystemBarProperties` 将状态栏、导航栏背景设为阅读背景色，深色底用白色图标、浅色底用深色图标，并设置窗口背景色；`onPageHide`/`aboutToDisappear` 恢复书架底色 `#F7F0E9`。这样截图中状态栏/导航栏的白色带被阅读背景覆盖。
- **全屏底部进度条**：`build()` 根 Stack 在上下工具栏隐藏时叠加 `fullscreenProgressBar()`，位于页面最下方（根 Stack 高度 100% 且 `FlexAlign.End`，`HitTestMode.None` 不阻挡手势），进度宽度取 `progressPercent`，不改变正文布局高度。
- **分页填满页末行**：`ReaderPagination.paginateChapterFragments` 移除三类提前换页规则：标题+下一段最小高度的 keep-with-next、页底仅剩 1 行时整段下移、为防止孤行主动减少 `take`。循环现在始终 `take = min(remainingLines, capacityLines)`，即当前栏填满所有可用行；分页边界取最后一条可显示行的 `charEnd`。配合首行容量修正与全屏重排（稳定 `layoutAnchor`），全屏时页面中断点落在渲染区最后一行最后一个能显示的字符。
- 最终回归：全部 13 个 Node 测试 exit 0；clean build `BUILD SUCCESSFUL in 34 s 123 ms`、0 error、254 ArkTS warning；verify 32/32；最终 HAP 2,855,736 字节、SHA-256 `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659`。

### 2026-12-26 第四次修订（3/8 起始区手势、默认高灵敏度）

- 按用户新规则：下一页 = 起点在右 3/8（`x >= 5/8 width`）且向左滑；上一页 = 起点在左 3/8（`x <= 3/8 width`）且向右滑；**只判断起点，不限制终点位置**。横向位移占优时翻页绝对优先，不再检查终点仍在边缘。
- 横/竖两个 PanGesture 合并为一个无方向限制的 PanGesture（`GestureGroup(Parallel)` 内仍保留 TapGesture）；`handleReadingPan` 按位移主方向二选一：横向翻页优先，否则仅中间 1/3 执行垂直显隐（下滑隐藏、上滑显示）。加上 350ms 交叉时间戳，一次手势只会翻页或显隐。
- 灵敏度阈值：高 24vp、中 48vp、低 80vp；`defaultReaderSettings().swipePageSensitivity` 改为 `'high'`（默认较灵敏），设置面板切换顺序改为 高 → 中 → 低；高灵敏度标签写明“默认”。
- 构建/校验：全部 13 个 Node 测试 exit 0；clean build `BUILD SUCCESSFUL in 34 s 123 ms`，0 error，254 ArkTS warning；verify 32/32；最终 HAP 2,855,736 字节、SHA-256 `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659`。

## 1. 实际构建命令

先删除 `entry/build` 做 clean build，然后在同一目录设置环境并执行：

```powershell
$env:DEVECO_SDK_HOME=(Resolve-Path '.toolchain\command-line-tools\sdk').Path
$env:HVIGOR_USER_HOME=(Join-Path (Get-Location) '.toolchain\hvigor-user-home')
$env:NPM_CONFIG_CACHE=(Join-Path (Get-Location) '.toolchain\npm-cache')
$env:npm_config_cache=$env:NPM_CONFIG_CACHE
$env:JAVA_HOME='D:\Mathematica\SystemFiles\Java\Windows-x86-64'
$env:PATH="$env:JAVA_HOME\bin;$env:PATH"
& '.toolchain\command-line-tools\bin\hvigorw.bat' assembleHap --mode module -p product=default -p module=entry@default -p buildMode=release --no-daemon
```

构建日志：[final-build.log](<docs/final-build.log>)。

## 2. 构建结果

| 项目 | 结果 |
|---|---|
| hvigor 总结 | `BUILD SUCCESSFUL in 34 s 123 ms` |
| ArkTS 编译 | 0 error；约 254 条 ArkTS warning（主要是旧 API deprecated / 可能抛异常提示） |
| 签名配置 | 无 signingConfig，产物为 **unsigned** |
| 原始产物 | `entry/build/default/outputs/default/entry-default-unsigned.hap` |
| 原始大小 | `2,855,736` 字节 |
| 原始 SHA-256 | `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659` |
| 最终交付 HAP | `dist/ebookreader-entry-default-unsigned.hap`（与原始逐字节一致） |
| 最终大小 | `2,855,736` 字节 |
| 最终 SHA-256 | `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659` |
| HAP 条目数 | 14 |
| HAP 校验 | `tools/verify_hap.py` **32/32 PASS**，记录见 [HAP_VERIFY.json](<docs/HAP_VERIFY.json>) |

> **未签名（unsigned）HAP 不能直接安装。需使用 DevEco Studio 配置签名，或由小白调试助手等工具自动签名后再安装。工作区没有可用签名材料，未伪造签名。**

首次构建（修复前）在 `services/ReadingHistoryExportService.ets` 报一处 `arkts-no-untyped-obj-literals`：导出 JSON 包装对象没有显式接口。已新增 `ReadingHistoryDateRange`、`ReadingHistoryJsonExport` 接口，改为显式类型对象；第二次 clean build 通过。

## 3. 1.4.0 主要源码交付

- 阅读器：字符索引/字符进度防抖保存、片段分页、旋转/分屏重排、有效阅读计时、滑动翻页、中央点击显隐工具栏。
- 阅读设置：滑动开关与灵敏度、空闲阈值、小图阈值、边框裁剪设置、空行清理默认值。
- 图片：头部真实宽高读取与 hydration；按尺寸计算分页高度和块级布局。
- 统计：Canvas 阅读统计页、CSV/JSON 导出、设置页入口。
- BGM：MediaKit AVPlayer 服务、音频导入/删除/播放控制/循环/音量/淡入淡出/生命周期暂停、BgmPanel。
- 转换/拆分：空行清理选项与 TXT 输出应用。
- 书架：新增默认文件夹图标视图；卡片显示封面缩略、数量、最近书名，点击进入文件夹；保留原有文件夹筛选、重命名/删除确认、网格与列表。
- 版本/手册：1.4.0 项目版本；内置《食用指北》1.4.0（309,413 字节，SHA-256 `5bfa98e96a9d31e8a0d65595c6e25e905442a1882a219e3672febf574219b1ea`；10 章、187 块、3 弹注、3 ruby、2 图片）。

## 4. 测试

本轮构建前运行了现有 Node 测试脚本：

- annotation-colors 7、core 13、encoding 98、fileservice 22、folders-export 10、image-actions 9、image-album-share 6、manual-book 31、parsers 9、reader-pagination 16、ui-options 11：**全部 exit 0，共 232 项计数断言**。
- `test-epub-images.cjs`：`EPUB_IMAGE_PARSE_PASS`。
- `repro-epub.cjs`：exit 0。
- `test-reader-pagination.cjs` 已针对 1.4.0 Reader 片段分页更新源码断言并通过；`test-manual-book.cjs` 已更新到 1.4.0 并通过 31/31。
- 注意：这些是现有测试；没有新增的独立测试套件覆盖所有新纯函数/新 UI/AVPlayer/Canvas 真机行为。

## 5. 已知限制与未完成项

- **实机验证**：每次交付的应用均已在 HarmonyOS 手机上完成实机验证；已实现功能未发现明显 bug（2026-12-26，用户真机确认）。包括阅读滑动与点击显隐、Canvas、AVPlayer、系统文件选择器、相册与分享。
- 无签名材料，最终 HAP 为 unsigned。
- `trimImageBorders` 只有设置和纯函数，Reader 尚未接通实际像素裁剪。
- 小图“内联”当前是按阈值缩小后在块内居中显示，不是文字行流内联。
- 空行清理没有预览确认 UI；Reader 渲染尚未应用空行清理；TXT 转换/拆分导出才应用。
- 旧 README 与旧报告中的 v1.3.0 构建数据已归档为 `docs/BUILD_REPORT-1.3.0.md`、`docs/VERIFICATION-1.3.0.md` 等；当前 README 交付表将按本次最终值更新。
- 更完整的 1.4.0 变更与限制见根目录 [RELEASE_NOTES.md](<RELEASE_NOTES.md>)。
