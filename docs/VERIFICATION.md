# みゃー姉 v1.4.1 验证记录

验证日期：2027-01-02（v1.4.1 当前交付值）；以下 v1.4.0 记录保留为历史归档
最终 HAP：`dist/ebookreader-entry-default-unsigned.hap`
大小：`2,881,233` 字节
SHA-256：`32c4dc4b7b61c4bccfae1b963c9eb0b32a3e6879816ac0773c1cba0015f50c9c`

## 0. v1.4.1 当前复验（2027-01-02）

- 行间图片与注标：EPUB/HTML 段落中的小图保留正文顺序；有限 CSS 读取 `em` 相对尺寸、宽高比和垂直对齐；段间大图继续独立显示。图片式脚注图标走正文行内 ImageSpan，文字注标显示红色圆角徽章；注释卡片在点击位置附近展开，列表脚注保留项目符号。
- 手势：左右区域点击分别上一页/下一页，中间三分之一点击显隐菜单；水平滑动不限制起手区域，方向锁定、18vp 起判、8vp 触摸位移过滤、快速轻扫、点击去重与 18vp 系统边缘保护。长按选择后拖动选择柄不再清空选区或触发翻页；`onActionCancel` 复位方向/起点。
- 动画：默认 200ms 整页平移，下一页从右进入、上一页从左进入；页面索引/进度/渲染 key 在动画前同步提交；旧版本默认 `none` 在 schemaVersion<2 时一次性迁移为 `slide`。
- 手册：v1.4.1，rawfile 310,754 字节，SHA-256 `da5badb47bd4593f79f75a5e29b684ecccedff69f2eb108dbabd6a4c880b2d55`，解析 10 章、198 块、3 弹注、3 ruby、2 张图片、9 个顶层 TOC；`MANUAL_SEED_KEY=manual_book_seed_v141`，legacy 包含 v110/v120/v130/v140；手册测试 33 项通过。
- 回归：15 个 Node 测试文件全部 exit 0；用户提供的 EPUB 图片式脚注集成测试通过；clean build `BUILD SUCCESSFUL in 29 s 134 ms`，0 ArkTS error；`verify_hap.py` 32/32 PASS；最终 HAP 2,881,233 字节、SHA-256 `32c4dc4b7b61c4bccfae1b963c9eb0b32a3e6879816ac0773c1cba0015f50c9c`。
- 实机状态：v1.4.1 的自动化与构建校验已通过；该版本的最终手势手感和手册展示仍以安装后的手机实测为准。

## 1. 构建

### 2026-12-26 修订复验

- 用户反馈项：进度记录、竖屏/横屏切换跳页、页尾只到行中未填到行末、滑动与单击全屏手势冲突、设置页缺 BGM 导入入口。
- 修复：稳定 `layoutAnchor` 进度锚点 + `locationAtAbsolute` 精确块/原始偏移；重复重排使用统一锚点；首行分页容量扣减缩进/列表前缀的 2 字符宽度；左右 1/3 边缘向内滑动翻页、中间 1/3 单击全屏；Settings 新增 BGM 导入卡片。
- 复验：定向首行切片 `14,16,16,11`；锚点 `520` 在多轮 360×610/640×360/840×480 重排后均落在包含它的 page（page 3 range 520..696 或 10 页时的 page 2 range 520..762）；全部 13 个 Node 测试 exit 0；clean build `BUILD SUCCESSFUL in 34 s 123 ms`、0 error、254 ArkTS warning；verify 32/32；新的最终 HAP 大小 2,855,736 字节、SHA-256 `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659`。

### 2026-12-26 第二次修订复验

- 用户追加反馈：主菜单书架进度文字/进度条要完全退出重启才刷新；单击无法全屏隐藏上下工具栏。
- 书架根因修复：Index 的 Grid/List ForEach key 从 `book.id` 改为 `bookRenderKey(book)`（含 progress、lastOpenedAt、updatedAt、title、author、group）；同一 Book 对象原地更新时 ForEach 现在会重建对应卡片。onPageShow 的 reload 已保留。
- 全屏手势修复：Scroll 上增加并行 TapGesture 与可重复触发的 onClick 共用 220ms 防抖；中间 1/3 全域可单击切换工具栏；额外提供中心区域下滑隐藏、上滑显示；原来的左右 1/3 边缘滑动翻页保留。
- 残留选区修复：翻页/重排会清空 `selBlockIndex`；中心点击/竖向手势遇到选区先清一次，避免永久被守卫拦截。
- 构建/校验：全部 13 个 Node 测试 exit 0；clean build `BUILD SUCCESSFUL in 34 s 123 ms`，0 error，254 ArkTS warning；verify 32/32；HAP 2,855,736 字节，SHA-256 `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659`。

### 2026-12-26 第三次修订复验

- 用户反馈：翻页时仍误触发上下栏显隐；全屏应显示底部进度条；上下出现白色系统栏边；分页仍可能提前结束。
- 互斥修复：`lastPageTurnAt` + `lastBarsToggleAt` 交叉时间戳；翻页/显隐任一发生后 350ms 内拒绝另一种效果。原 220ms 防抖保留用于同一显隐的 onClick/TapGesture 双路径去重。
- 显示修复：`applyReaderSystemBars` 使用 `window.SystemBarProperties` 把 status/navigation bar color 设为当前阅读背景，content color 根据亮度切换；`restoreShelfSystemBars` 离开阅读页恢复 `#F7F0E9`；`setWindowBackgroundColor` 同步。
- 全屏进度条：根 Stack 叠加 `fullscreenProgressBar`（高度 100%、底部对齐、HitTestMode.None、宽度=progressPercent），仅在 `!barsVisible && !loading && errorText.length===0` 时显示，不引起正文布局变化。
- 分页修复：移除标题 keep-with-next、页底剩 1 行整段下移、widow/orphan 减少 take 三处提前换页逻辑；每页始终填满当前容量行，边界为最后一行末字符。已有定向复核：首行切片 `14,16,16,11`；锚点 `520` 多轮重排仍落于包含它的页；全部 13 个 Node 测试 exit 0。
- 构建/校验：`BUILD SUCCESSFUL in 34 s 123 ms`，0 error，254 ArkTS warning；verify 32/32；最终 HAP 2,855,736 字节，SHA-256 `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659`。

### 2026-12-26 第四次修订复验（手势区规则）

- 用户指定：翻页优先；下一页起点右 3/8、向左；上一页起点左 3/8、向右；只看起点不看终点；灵敏度可调、默认较灵敏；菜单显隐仍为中间 1/3 单击/下滑/上滑。
- 实现：单个无方向限制 PanGesture；横向占优优先翻页，条件为 `dx>0 && startX<=3/8`（上一页）、`dx<0 && startX>=5/8`（下一页）；阈值高/中/低=24/48/80vp；默认 `swipePageSensitivity='high'`。垂直分支仅中间 1/3 生效。单次滑动只走一个分支；350ms 交叉时间戳保证不会翻页+显隐同时发生。
- 验证：全部 13 个 Node 测试 exit 0；clean build `BUILD SUCCESSFUL in 34 s 123 ms`，0 error，254 ArkTS warning；verify 32/32；HAP 2,855,736 字节，SHA-256 `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659`。交付应用已由用户在 HarmonyOS 手机上完成实机验证，包含手势操作。

- clean build（先删除 `entry/build`）执行 `hvigorw assembleHap --mode module -p product=default -p module=entry@default -p buildMode=release --no-daemon`。
- 结果：`BUILD SUCCESSFUL in 34 s 123 ms`，exit code 0。
- 首次构建失败：`ReadingHistoryExportService.ets` 的 JSON 包装对象缺少显式类型（arkts-no-untyped-obj-literals）。已添加 `ReadingHistoryDateRange` 与 `ReadingHistoryJsonExport` 接口并改为显式类型赋值；重新 clean build 成功。
- 日志：[final-build.log](<docs/final-build.log>)。0 ArkTS error；254 条 ArkTS warning（旧 API deprecated、函数可能抛异常等提示）；另有无 signingConfig 等 hvigor warning。
- 原始与最终 HAP 字节一致：`2,855,736` 字节，SHA-256 `b9605353264e8469c3fc43d2a331ed8b0f0b5fef5609eed6b6356524628c2659`。

## 2. HAP 校验

`tools/verify_hap.py`：**32/32 PASS**，退出码 0。输出记录见 [HAP_VERIFY.json](<docs/HAP_VERIFY.json>)。

覆盖的关键项包括：

- zip 完整性，原始/最终哈希相等，`ets/modules.abc` 存在
- `bundleName=com.example.ebookreader`，模块 `entry`，版本 `versionName=1.4.1` / `versionCode=1000403`
- release/非 debug，无权限声明，无签名条目
- 应用名、图标资源、startIcon 来源与哈希
- 7 个页面注册（包含新增的 `pages/ReadingStats`）；verify 使用 `all_required_pages_registered` 检查全部页面，`HAP_VERIFY.json` 的 pages 列表包含 7 项
- 5 个编码 rawfile 和内置手册 rawfile 存在，手册与源文件/报告哈希一致
- HAP 条目 14 个

## 3. 内置手册

- rawfile：310,754 字节，SHA-256 `da5badb47bd4593f79f75a5e29b684ecccedff69f2eb108dbabd6a4c880b2d55`
- 实际解析：10 章（封面 + 9 章），198 个内容块，3 条弹注、3 个 ruby、2 张图片、9 个顶层 TOC 项
- `docs/MANUAL_EPUB_REPORT.json`：`manual_version="1.4.1"`，哈希/大小与 rawfile 一致
- 手册版本一致性：AppScope versionName、ManualBook `MANUAL_BOOK_VERSION`、报告 manual_version、Settings 关于文字都是 1.4.1；legacy keys 包含 v110/v120/v130/v140
- `node tests/test-manual-book.cjs`：33/33 通过

## 4. Node 测试（构建前）

| 套件 | 结果 |
|---|---|
| annotation-colors | 7 项通过 |
| core | 13 项通过 |
| encoding | 98 项通过 |
| epub-images | `EPUB_IMAGE_PARSE_PASS` |
| fileservice | 22 项通过 |
| folders-export | 10 项通过 |
| image-actions | 9 项通过 |
| image-album-share | 6 项通过 |
| manual-book | 31 项通过 |
| parsers | 9 项通过 |
| reader-pagination | 16 项通过（已更新到片段分页与字符恢复源码断言） |
| ui-options | 11 项通过 |
| repro-epub | exit 0 |

以上合计 232 项计数断言、11 个带计数的测试文件，全部 exit 0。测试是 Node 层纯函数/源码断言/部分真实服务（stub kit）测试；交付应用另有用户 HarmonyOS 手机实机验证。

## 5. 实机验证与已知限制

- **实机验证**：每次交付的应用均已在 HarmonyOS 手机上完成实机验证；已实现功能未发现明显 bug。用户已在真机验证 Reader 滑动、工具栏显隐、Canvas 绘制、AVPlayer 播放、系统文件选择器、文件保存、相册与分享。
- 新增的字符索引、ReadingActivity、ImageLayoutRule、ReadingChartData、TextCleanup、ReadingHistoryExportService 尚未建立各自的完整独立单测；本轮只跑了已有测试并改了旧分页/手册断言。
- `trimImageBorders` 尚未接实际像素裁剪；小图是缩小块内显示而非文字行内联；空行清理无预览确认、Reader 未应用；TXT 清理不保留 Markdown 围栏内空行。
- 旧 v1.3.0 的验证和构建报告已归档为 `docs/VERIFICATION-1.3.0.md`、`docs/BUILD_REPORT-1.3.0.md`；README 历史段落中 v1.3.0 的旧数据为历史归档，不应作为 1.4.0 结果。
