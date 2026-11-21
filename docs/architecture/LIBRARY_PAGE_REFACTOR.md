# 收藏页职责拆分

日期 2026-11-22。本轮拆分 `lib/screens/library_page.dart`，入口由 1,257 行降至 521 行。

## 模块边界

| 文件 | 行数 | 职责 |
| --- | ---: | --- |
| `lib/screens/library_page.dart` | 521 | 兼容入口、账号和偏好生命周期、结果缓存、筛选与多选状态、滚动控制、导航及章节操作 |
| `domain/library_filtering.dart` | 141 | 筛选与排序枚举、关键词规范化、类型计数、进度判断、比较规则和筛选文案 |
| `presentation/library_controls.dart` | 286 | 头部、视图入口、同步与数量提示、多选工具栏 |
| `presentation/library_filter_controls.dart` | 262 | 搜索、类型及状态筛选、筛选摘要、底部弹层和局部草稿 |
| `presentation/library_collection_sliver.dart` | 128 | 空态、列表与海报网格、懒加载及卡片操作接线 |

新增文件位于 `lib/features/collection/`。领域模块只导入收藏模型。首页、主页容器和个人页沿用原 `openCollectionLibrary` 或 `LibraryPage` 入口。

## 兼容性与状态归属

- `LibraryProgressFilter` 沿用 `all`、`notStarted`、`inProgress`、`completed`。`LibrarySort` 沿用 `updated`、`title`、`rating`、`progress`。偏好继续按原字段读写，旧 SQLite 数据中的枚举名保持兼容。
- 页面在打开筛选弹层前立即递增 `_preferenceRevision`。确认操作先由页面校验存活状态及账号并同步提交，再关闭弹层。取消只丢弃弹层草稿。
- 账号偏好读写、快捷入口隔离、180 毫秒搜索防抖和缓存命中规则留在页面。命中源列表身份与六个筛选值时，沿用已有结果和类型计数。
- 多选集合由页面持有，工具栏按当前可见 ID 派生显示和提交范围。批量页仍从完整收藏读取选中项，并在返回时核对账号。统计页继续订阅当前收藏快照，并在账号变化后显示原提示。
- 刷新、滚动与回顶共用原控制器。内容区沿用原 Sliver、卡片、键、tooltip、语义标签和长按行为。详情和章节弹层沿用卡片所在的导航上下文，下一集动作与 10 秒撤销由原会话接口和原提示组件处理。

## 验证

每批均通过架构自检、固定 SDK 的 `analyze --no-pub lib test` 及六个既有关联测试。原测试断言保持原样。

| 批次 | 迁移及定向回归 | 测试通过 |
| --- | --- | ---: |
| 1 | 领域筛选与排序，验证旧枚举名、进度边界和源列表顺序 | 114 |
| 2 | 头部、筛选弹层与多选工具栏，验证迟到偏好、换账号和快捷入口 | 118 |
| 3 | 内容区与卡片回调，验证空态、下一集、撤销及过期 | 139 |

渲染基线和重构后使用相同的数据、字体和背景夹具。320、390、1200 像素宽度、1.0 和 1.8 倍字号、浅色和深色、默认与自定义毛玻璃背景共 24 种组合。每组对比默认、列表、两列、三列、多选和筛选弹层六种场景。144 对截图逐像素一致，PNG 字节也一致。

文档定稿后以 `./tool/verify_all.ps1 -Mode Quick -Areas flutter,tools` 复验。交付结果以 `.dart_tool/verification/<run>/results.json` 对应的源指纹和检查状态为准。验证使用本地 Flutter 自动化与工具检查，Full、设备冒烟、云端 CI 和真实账号验收未执行。
