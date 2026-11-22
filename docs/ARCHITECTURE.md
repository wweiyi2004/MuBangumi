# 架构与模块边界

本文记录 MuBangumi Flutter 主应用的当前分层结构、关键数据契约与安全边界。结构守护由 CI 中的 `python tool/verify_architecture.py --self-test` 强制执行。

## 1. 仓库与 `lib/` 分层

```text
lib/
├─ main.dart / app.dart    # 启动入口、ProviderScope 与登录阶段根路由
├─ core/                   # 基础设施：network、storage、auth、backup、insights、recommend、social、notifications、update、layout、theme、shortcuts、widget
├─ features/               # 按业务域拆出的 domain / application / presentation
│  ├─ auth/                # 凭据读写、令牌刷新与过期判定
│  ├─ collection/          # 收藏加载/编辑、数据合并、筛选领域、统计页与收藏页组件
│  ├─ sync/                # 同步队列模型、上传调度、重试与网络恢复协调
│  ├─ community/           # 社区展示与交互组件
│  ├─ pm/                  # 私信邮箱、会话聊天、写信与共享输入组件
│  ├─ subject_detail/      # 章节、评论、好友与补充资料加载及展示区块
│  ├─ schedule/            # 新番表搜索、季度选择、周表/列表与操作菜单
│  ├─ discover/            # 发现页筛选与浏览组件
│  ├─ score_comparison/    # 评分历史对比图表与导出
│  ├─ tier_print/          # 排行打印工坊
│  └─ anime_appreciation/  # 番键会原生管理/参与、服务宿主与离线参与记录
├─ models/                 # 跨模块共享实体模型
├─ navigation/             # 路由目的地描述与集中装配（避免页面互相 import）
├─ state/                  # Riverpod 控制器与作用域服务 Provider
├─ screens/                # 顶层页面入口（保持页面状态编排与兼容构造器）
└─ widgets/                # 跨页面复用通用组件
```

**强制依赖约束**：
- `lib/` 下不允许出现 import/export 循环依赖。
- `lib/core/` 与 `lib/features/*/application/`、`domain/` 不得反向依赖 `screens/`、`widgets/` 或全局 `state/` 控制器。
- 认证网络服务（`CommunityService`、`PmService`）由 `lib/state/service_providers.dart` 按 `ProviderContainer` 创建与释放，禁止退回全局静态单例。

## 2. 三个独立的凭据域

三类身份严格隔离，均带显式账号归属校验，互不串联清除：

| 凭据域 | 存储位置 | 生命周期与边界 |
| --- | --- | --- |
| **Bangumi API 凭据**（OAuth / Access Token） | 系统安全存储（`TokenStore`） | `SessionCredentials` 负责成组读写与并发刷新合并；`/me` 验证成功后与当前凭据绑定写入，离线恢复只信任安全存储绑定的身份，不再以 SQLite 旧快照决定登录账号。 |
| **官网会话 Cookie**（私信、小组网页） | 系统安全存储 + WebView | 由 `lib/state/account_access_controller.dart` 与 `WebsiteSessionController` 统一核验；核验请求只带 Cookie，不混入 API Bearer Token。官网会话过期或账号不一致只限制网页/私信功能，不退出正常 API 登录。退出登录时串行清理持久化与浏览器 Cookie。 |
| **番键会参与凭据** | 系统安全存储 + `banjian/participation.sqlite` | 独立于 Bangumi 账号；参与 Token 与完整邀请链接留在安全存储，待提交命令与快照缓存分开存放在 SQLite。 |

## 3. 离线优先与本地存储边界

- **收藏与进度写入（幂等目标状态）**：`lib/core/storage/bangumi_sync_store.dart` 先落盘 SQLite 再乐观更新界面；由 `lib/features/sync/application/pending_sync_controller.dart` 负责合并最终意图、按账号校验与上传重试。
- **网络恢复调度**：`lib/features/sync/application/network_recovery_controller.dart` 在前台合并 600ms 内的网络恢复事件，先补传待同步队列，再刷新收藏；断网或接口不可用时保留本地快照并显示保存时间。
- **离线快照与完整性**：`SnapshotCache` / `CommunityCache` 对个人收藏快照与章节快照免除 30 天年龄淘汰，容量上限为 2,000 条 / 64 MiB JSON（单份收藏快照最多 4,000 项）。快照记录完整性标记（`complete` / `partial` / `unknown`），统计与导出不会将不完整快照误当成完整收藏。
- **社区持久化缓存**：按账号命名空间隔离，切号或退出时只清理对应账号的可丢弃缓存，不删除草稿、新番表或待同步队列。
- **Windows 数据路径**：可丢弃缓存与个人数据库存放在系统用户目录，不依赖或信任可执行文件旁的旧目录，避免便携目录覆盖升级导致数据污染。

## 4. 异步命令队列与写入保护

应用按操作语义采用不同写入策略：

- **读操作 / 搜索 / 详情**：并行加载、短时缓存与请求合并，按账号/请求代次丢弃迟到响应。
- **收藏 / 章节进度**：可覆盖目标状态，入离线同步队列自动合并并重试。
- **站内私信（不可重复追加写）**：`lib/core/storage/pm_draft_store.dart` 将不可变发送命令与草稿清除同事务写入 SQLite，按收件人 FIFO 串行执行。崩溃时未发起 POST 的任务可恢复；**已开始 POST 但超时/5xx/结果不明的任务标记为“结果待确认”，绝不自动重发**，仅支持回读会话核对后由用户决定。
- **社区 P1 写入**：小组、条目话题、日志、动态、好友等写入共享 `lib/core/network/community_write_client.dart`，每次写前后核对账号修订号；旧账号迟到 401 不得刷新新账号凭据或污染新账号缓存。含人机验证（Turnstile）的提交不入队盲目重放。

## 5. 核心重构后的模块入口速查

| 领域 | 兼容入口 | 拆分后的核心协作模块 |
| --- | --- | --- |
| 会话与凭据 | `lib/state/session_controller.dart` | `features/auth/application/session_credentials.dart`、`features/sync/application/pending_sync_controller.dart`、`state/account_access_controller.dart` |
| 收藏加载与编辑 | `lib/state/session_controller.dart` | `features/collection/application/collection_loader.dart`、`collection_editor.dart`、`domain/collection_reconciler.dart` |
| 收藏页 | `lib/screens/library_page.dart` | `features/collection/domain/library_filtering.dart`（保留持久化枚举 `.name`）、`presentation/library_*.dart` |
| 收藏统计与回顾 | `lib/screens/collection_stats_page.dart` | `features/collection/presentation/collection_stats_*.dart`（手账、图表、概览、年度、片段弹层、导出分享） |
| 社区网络服务 | `lib/core/network/community_service.dart` | `lib/core/network/community/` 下 14 个子域协作者（账号、共享请求/错误、快照、目录、人物/角色收藏、日志、好友、提醒、小组/发帖、超展开/话题、时光机） |
| 番剧详情与新番表 | `lib/screens/subject_detail_page.dart`、`schedule_page.dart` | `features/subject_detail/`、`features/schedule/` |
| 站内私信 | `lib/screens/pm_page.dart`、`lib/core/network/pm_service.dart` | `features/pm/presentation/`、`core/storage/pm_draft_store.dart` |
