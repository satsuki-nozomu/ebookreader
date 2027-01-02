# v1.4.1 目录与新增文件（摘要）

旧版完整树见 `docs/DIRECTORY_TREE-1.3.0.md`。1.4.1 关键文件：

```
ebookreader/
  AppScope/app.json5                         versionName 1.4.1 / versionCode 1000403
  README.md                                  v1.4.1 项目介绍
  RELEASE_NOTES.md                           v1.4.1 发行说明
  entry/src/main/ets/
    common/TextCleanup.ets                   空行清理纯函数
    model/Models.ets                         PageFragment/ReadingPage/DailyBookStat/BgmTrack/BgmSettings/新 ReaderSettings 字段
    model/Options.ets                        ConversionOptions 新清理字段
    parser/ImageDimensions.ets               图片文件头尺寸解析
    parser/ResourceHelper.ets                尺寸读取与 hydration
    reader/ReadingPosition.ets               字符索引与精确进度
    reader/ReaderPagination.ets              片段分页
    reader/ReadingActivity.ets               前台/页面可见/空闲活动计时
    reader/ImageLayoutRule.ets               图片大小规则与边框检测纯函数
    reader/ReadingChartData.ets              图表数据/筛选/堆叠
    services/StatsService.ets                速度/按书指标/最近会话
    services/UserDataService.ets             新进度与 dailyBookStats 备份
    services/ReadingHistoryExportService.ets CSV/JSON 阅读记录导出
    services/BgmService.ets                  MediaKit AVPlayer BGM 服务
    entryability/EntryAbility.ets            前后台事件入口
    pages/Reader.ets                         字符进度/活动计时/片段渲染/滑动/显隐/BGM
    pages/ReadingStats.ets                   Canvas 图表与导出页
    pages/Settings.ets                       统计入口 + 关于版本 1.4.0
    pages/Index.ets                          默认文件夹图标视图 + 网格/列表
    pages/ConversionCenter.ets               空行清理选项并传入转换/拆分
    pages/SplitDocument.ets                  空行清理拆分选项
    components/ReaderSettingsPanel.ets       新设置项
    components/BgmPanel.ets                  BGM 面板
    manual/ManualBook.ets                    v140 种子/旧键 v110,v120,v130/手册版本 1.4.0
  main_pages.json                            新增 pages/ReadingStats（共 7 页）
  rawfile/manual_shizhi_zhibei.epub          309,413 字节，v1.4.0
tests/test-manual-book.cjs                   v1.4.0 断言
tests/test-reader-pagination.cjs             片段分页源码断言
tools/make_manual_epub.py                    v1.4.0 手册生成器
tools/verify_hap.py                          版本与七页面检查
docs/BUILD_REPORT.md                         v1.4.0 构建报告
docs/VERIFICATION.md                         v1.4.0 验证记录
docs/HAP_VERIFY.json                         verify 32/32
docs/final-build.log                         clean build 日志
docs/MANUAL_EPUB_REPORT.json                 manual_version 1.4.0
dist/ebookreader-entry-default-unsigned.hap  最终 unsigned HAP
dist/SHA256SUMS.txt                          最终文件校验
dist/ebookreader-project-source-and-hap.zip  源码/文档/测试/工具/最终 HAP 归档
```

历史归档：`docs/BUILD_REPORT-1.3.0.md`、`docs/VERIFICATION-1.3.0.md`、`docs/DELIVERY_PLAN-1.3.0.md`、`docs/DIRECTORY_TREE-1.3.0.md`、`docs/final-build-1.3.0.log`。
