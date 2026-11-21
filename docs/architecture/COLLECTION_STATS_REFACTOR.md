# 收藏统计与回顾页职责拆分

日期 2026-11-22。本轮拆分 `lib/screens/collection_stats_page.dart`，页面入口由 1,654 行降至 375 行。

## 模块边界

| 文件 | 行数 | 职责 |
| --- | ---: | --- |
| `lib/screens/collection_stats_page.dart` | 375 | 兼容入口、统计请求与筛选状态、滚动与导航、导出按钮状态 |
| `collection_stats_ledger.dart` | 335 | 概览手账、年度摘要、紧凑指标和共用分区标签 |
| `collection_stats_charts.dart` | 258 | 收藏类型与状态分布、评分面板和评分柱图 |
| `collection_stats_overview.dart` | 147 | 概览动作、空态、统计与标签分区的展示组装 |
| `collection_stats_annual.dart` | 264 | 年度动作、月度图表、月份选择与片段分区的展示组装 |
| `collection_stats_memories.dart` | 204 | 片段预览、单双列布局和共用收藏卡片 |
| `collection_stats_memories_sheet.dart` | 167 | 完整记录弹层、局部搜索和排序、键盘布局 |
| `collection_stats_actions.dart` | 159 | 原工具栏、JSON 导出及概览与年度图片分享入口 |

新增模块均位于 `lib/features/collection/presentation/`。页面公开类和构造函数沿用原路径，收藏页继续通过原入口打开统计与回顾。

## 状态与交互边界

- 页面继续持有类型、年度、月份、分区及预览排序。统计计算、500 条分界、后台请求合并和旧账号结果拦截保留在原 State。
- 概览和年度的分区仍是原 `ListView` 的同级子项，沿用 `PageStorageKey('stats:$_annual')`。图表和卡片以只读数据和回调接线，沿用布局阈值、tooltip、语义标签和主题。
- 记录弹层自行维护搜索控制器、排序和匹配结果。列表在原弹层构建时取值，条目仍从卡片所在的上下文打开原路由。
- JSON 导出以打开菜单时的账号核对操作归属。菜单返回后和编码前后按需读取实时的账号、收藏、覆盖范围和存活状态。`finally` 仍恢复页面按钮状态，原导出按钮的 `GlobalKey` 提供分享锚点。
- 卡片分享沿用原调用上下文、`ShareContent.collection` 和 `ContentShareSheet`。公开收藏过滤、年份与类型范围、部分加载标记、图片导出及平台反馈由原逻辑处理。

## 验证

每批均通过架构自检和固定 SDK 的 `analyze --no-pub lib test`。三批均包含原导出、后台统计和统计体验测试。

| 批次 | 范围 | 定向测试通过 |
| --- | --- | ---: |
| 1 | 纯展示区块，含统计计算和背景回归 | 72 |
| 2 | 完整记录弹层，含排序隔离、详情跳转及迁移前的导出基线 | 69 |
| 3 | 工具栏和导出分享，含 JSON 快照时机、账号切换、页面移除与图片分享回归 | 74 |

渲染前后使用同一份收藏数据、字体和背景夹具。320、390、1200 像素宽度与 1.0、1.8 倍字号交叉覆盖浅色、深色和自定义背景，共 24 种组合。每组对比概览、评分、月度图表、片段预览和键盘打开的记录弹层。120 对截图逐像素一致，PNG 字节也一致。既有测试断言保持原样。

文档定稿后的仓库检查使用 `./tool/verify_all.ps1 -Mode Quick -Areas flutter,tools`，交付以 `.dart_tool/verification/<run>/results.json` 对应的源指纹与检查结果为准。本轮验证范围为本地 Flutter 自动化、合成平台调用和工具检查，Full、设备冒烟、云端 CI 和实际系统分享验收未执行。
