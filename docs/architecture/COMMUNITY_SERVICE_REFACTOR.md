# 社区服务职责拆分

日期 2026-11-22。本轮拆分 `lib/core/network/community_service.dart`。原入口由 2,582 行降至 779 行，减少 1,803 行，约 70%。

## 模块边界

| 文件 | 行数 | 职责 |
| --- | ---: | --- |
| `community_service.dart` | 779 | 兼容入口、依赖组装、账号生命周期和跨模块清理顺序 |
| `community/community_account.dart` | 160 | API 账号资料与修订号、网页会话读取、账号与内容通知、NSFW 偏好 |
| `community/community_requests.dart` | 299 | 共享 P1 和官网客户端、读取合并、内存缓存、写入错误映射入口 |
| `community/community_request_errors.dart` | 85 | 公共错误与登录页判断、HTTP 错误文案、私密小组拒绝识别 |
| `community/community_snapshots.dart` | 70 | 账号命名空间、持久缓存读写校验、账号清理和动态快照失效 |
| `community/community_indexes.dart` | 178 | 番剧单列表、详情、收藏和条目管理 |
| `community/community_mono_collections.dart` | 53 | 人物和角色收藏及关联的动态快照失效 |
| `community/community_blogs.dart` | 168 | 日志读取、写入、权限判断和提交结果只读核对 |
| `community/community_friends.dart` | 250 | 用户简介、好友分页、关系修改、好友修订号和状态缓存 |
| `community/community_notices.dart` | 120 | 电波提醒读取与清理、回复摘要加载和进度回调 |
| `community/community_groups.dart` | 247 | 小组列表、详情、成员、话题分页和成员修订号 |
| `community/community_group_publication.dart` | 257 | 小组发帖回执、成员资格拒绝时的官网回退和已发话题核对 |
| `community/community_topic_reads.dart` | 287 | 超展开、条目讨论、话题正文及小组正文读取回退 |
| `community/community_topic_writes.dart` | 252 | 条目发帖、回复、编辑、删除、贴贴与线程缓存失效 |
| `community/community_timeline.dart` | 441 | 官网优先读取、官网页码与 P1 游标、快照、动态写入和提交核对 |

## 兼容性与请求归属

- 原类逐项核对了 83 项公开声明，包括普通构造器和 `CommunityService.test`。四个原有顶层符号继续通过原入口导入。源码中的公开方法互调沿用门面的虚分派，包括提醒摘要调用 `loadTopic`、好友分页调用 `loadFriends`、同意好友申请调用 `addFriend`，以及设置 NSFW 后调用 `refreshContentAfterPreferenceChange`。核对覆盖 19 个直接继承类和 `ApiTimelineFixture`。
- 每个服务实例共用一份 `CommunityWriteClient`、一份 `CommunityWebsiteClient` 和一份账号修订号。两个客户端按请求读取门面的刷新、网页会话校验和失败报告回调。旧账号的迟到响应先经过账号校验，再决定是否刷新、回退或清理缓存。
- 门面协调 Token 更新、用户名切换、账号缓存清理、内存释放、销毁和内容偏好更新。好友模块持有好友修订号及列表缓存。小组模块持有成员修订号，话题读取使用同一份账号、成员和内容修订校验。
- 持久快照沿用原有键和账号命名空间。删除动态快照时先确定全部键，再开始异步删除。日志和小组发帖的结果核对继续通过读取确认是否已发出。结果仍不确定时保留原异常和文案。

## 分批验证

每批均通过架构自检以及固定 SDK 的 `flutter analyze --no-pub lib test`。聚焦测试包含 `community_service_test.dart`、`community_session_audit_test.dart` 和当批涉及的子域测试。

| 批次 | 范围 | 聚焦测试通过 |
| --- | --- | ---: |
| 1 | 账号、共享请求与快照、番剧单 | 111 |
| 2 | 人物与角色收藏、日志 | 111 |
| 3 | 好友、电波提醒 | 91 |
| 4 | 小组读取与发帖 | 156 |
| 5 | 超展开、条目话题与回复 | 104 |
| 6 | 时光机 | 153 |

`community_service_write_account_test.dart` 单独运行 27 项全部通过，覆盖四种 P1 写入方法的迟到 401，核对旧请求的发送次数、凭据刷新、官网回退和新账号缓存，并验证三个可变回调在客户端初始化后被替换的行为。原有测试断言保持原样。

## Quick 验证

首轮 `./tool/verify_all.ps1 -Mode Quick -Areas flutter,tools` 通过 16 项检查，Flutter 全量测试通过 2,062 项。报告为 `.dart_tool/verification/20261121-165922-24105d34/results.json`。报告将 `server`、`website` 和 `python` 标为跳过的区域。文档定稿后使用同一命令复验，交付结果以对应最终源指纹的 JSON 为准。

本轮使用本地合成请求和 Flutter 自动化测试。Full 构建、Windows 冒烟、Android 或 iOS 设备、云端 CI 和真实账号验收均未执行。
