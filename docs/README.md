# 文档导航

## 当前入口

- 项目概况与使用方法见 [项目 README](../README.md)。
- 开发环境、固定工具链与验证命令见 [开发与维护](../CONTRIBUTING.md) 和 [工具说明](../tool/README.md)。
- 发布、打包与工作区保护规则见 [仓库维护规则](../AGENTS.md)。漏洞报告流程见 [安全说明](../SECURITY.md)。
- 镜像配置与断点续传见 [Gitee 镜像维护指南](GITEE_MIRROR.md)。
- 阶段目标与验收条件见 [长期体验改进计划](UX_ROADMAP.md)。

## 正式发行说明

发行说明面向升级用户，按版本记录功能、升级方式和验证边界。完整的逐版本变更见 [CHANGELOG](../CHANGELOG.md)，正式版说明与维护交付记录的对应关系见 [发行索引](releases/README.md)。

- [2.5.1+4035](releases/2.5.1.md)
- [2.3.1+4029](releases/2.3.1.md)

## 维护交付

维护记录保留当时的实现状态、交付范围、发布准备与验收缺口。按版本和日期查阅可从 [维护索引](maintenance/README.md) 进入。

- [2.5.0+4034 交付范围与升级说明](maintenance/RELEASE_2.5.0.md)
- [2.4.2+4032 交付范围与验收边界](maintenance/RELEASE_2.4.2.md)
- [2.4.0+4030 交付范围与验收边界](maintenance/RELEASE_2.4.0.md)
- [2026-09-24 维护交付](maintenance/FOLLOWUP_2026-09-24.md)
- [2026-09-24 工作区交付起始快照](maintenance/WORKTREE_DELIVERY_2026-09-24.md)
- [2026-09-22 维护方案实施记录](maintenance/IMPLEMENTATION_2026-09-22.md)

## 架构与重构决策

- [系统架构概览（2026-10-22，HTML）](architecture/architecture-overview-2026-10-22.html)
- [全仓检查与可持续维护方案（2026-09-22）](architecture/PROJECT_MAINTENANCE_REVIEW_2026-09-22.md)
- [架构审查（2026-09-19）](architecture/ARCHITECTURE_REVIEW_2026-09-19.md)
- [架构修复与验收记录](architecture/ARCHITECTURE_FIXES_2026-09-19.md)，附[验证与构建结果](qa/architecture-fixes/)。
- [统一账号与登录改造清单](architecture/UNIFIED_ACCOUNT_PLAN.md)
- [异步交互与本地命令队列](architecture/ASYNC_COMMANDS.md)
- [番键会实施计划与状态](architecture/ANIME_APPRECIATION_PLAN.md)

职责拆分分为八个阶段。

1. [会话](architecture/SESSION_REFACTOR.md)
2. [收藏加载与编辑](architecture/COLLECTION_REFACTOR.md)
3. [番剧详情页](architecture/SUBJECT_DETAIL_REFACTOR.md)
4. [新番表](architecture/SCHEDULE_REFACTOR.md)
5. [私信与详情请求](architecture/PM_AND_SUBJECT_REQUESTS_REFACTOR.md)
6. [社区服务](architecture/COMMUNITY_SERVICE_REFACTOR.md)
7. [收藏统计与回顾页](architecture/COLLECTION_STATS_REFACTOR.md)
8. [收藏页](architecture/LIBRARY_PAGE_REFACTOR.md)

## QA 专题

每份记录适用于其标明的日期、版本和验证环境。构建、自动化检查、真机及真实账号验收以各自的记录为准。

### 登录与账号

- [账号 NSFW 偏好](qa/ACCOUNT_NSFW_PREFERENCE.md)
- [首次登录功能检测](qa/FIRST_LOGIN_ACCESS_CHECK_2026-10-21.md)
- [Android 登录恢复与本地数据修复](qa/LOGIN_AND_DATA_FIXES_2026-09-22.md)
- [Windows 发布包账号缓存事件](qa/LOGIN_PACKAGE_INCIDENT.md)
- [Windows 登录恢复入口](qa/LOGIN_REPAIR_ENTRY_2026-09-22.md)
- [统一账号与小组二维码](qa/UNIFIED_ACCOUNT_AND_GROUP_QR.md)
- [Android 网页补充验证修复](qa/WEBSITE_LOGIN_FIX_2026-09-19.md)
- [网页登录后仍需验证的排查](qa/WEBSITE_LOGIN_VERIFICATION_2026-09-21.md)
- [减少重复网页登录验证](qa/WEBSITE_SESSION_REUSE_2026-09-19.md)

### 社区与私信

- [Bangumi P1 判断逻辑核查](qa/BANGUMI_UPSTREAM_LOGIC_2026-09-22.md)
- [社区能力核查](qa/COMMUNITY_CAPABILITY_AUDIT.md)
- [社区功能补全](qa/COMMUNITY_EXPANSION.md)
- [社区原生功能实现](qa/COMMUNITY_NATIVE_FEATURES.md)
- [发帖与聊天重复验证排查](qa/COMMUNITY_VERIFICATION_LOOP_2026-09-21.md)
- [Cookie 登录与社区操作](qa/COOKIE_COMMUNITY_AUDIT_2026-09-23.md)
- [好友收藏与评论](qa/FRIEND_SUBJECT_COMMENTS.md)
- [小组功能专项复查](qa/GROUP_FEATURE_REVIEW_2026-09-22.md)
- [小组发帖结果确认](qa/GROUP_TOPIC_RECEIPTS_2026-09-22.md)
- [自建与管理小组的角色修复](qa/MANAGED_GROUP_ROLE_FIXES_2026-09-22.md)
- [消息、发布与加载反馈](qa/MESSAGE_LOADING_BBCODE_2026-10-14.md)
- [Android 消息验证返回与小组权限](qa/MOBILE_PM_RECOVERY_2026-09-21.md)
- [M1 私信草稿](qa/M1_PRIVATE_MESSAGE_DRAFTS.md)
- [私信聊天界面](qa/PM_CHAT_UI.md)
- [好友私信逻辑复审](qa/PM_LOGIC_AUDIT_2026-09-22.md)
- [好友消息请求与历史同步](qa/PM_REQUEST_STABILITY_2026-09-21.md)
- [动态同步排查](qa/TIMELINE_SYNC_2026-10-21.md)

### 离线同步与备份

- [离线体验](qa/OFFLINE_EXPERIENCE.md)
- [M6 本地备份与导入](qa/M6_LOCAL_BACKUP.md)
- [原生备份互导](qa/NATIVE_BACKUP_EXCHANGE.md)
- [外观、好友分组与加密配置迁移](qa/CUSTOMIZATION_TRANSFER_2026-10-01.md)

### 性能与包体

- [性能与搬运抽卡审查](qa/PERFORMANCE_AND_INTAKE_REVIEW_2026-10-15.md)
- [内存占用检查与优化](qa/MEMORY_OPTIMIZATION_2026-10-01.md)
- [Windows 背景调整无响应排查](qa/BACKGROUND_HANG_INVESTIGATION.md)
- [安装包体积优化](qa/PACKAGE_SIZE.md)

### 番键会

- [无音频番键会实现与试用](qa/banjian-implementation/README.md)
- [番键会 UI 设计稿](qa/banjian-ui/README.md)

### UI、布局与日常操作

- [布局审核稿](qa/LAYOUT_REVIEW.md)，附[布局截图目录](qa/layout-review/)与 [HTML 图册](qa/layout-review/index.html)。
- [设置页截图](qa/settings-review/)收录了桌面浅色、桌面深色和手机界面。
- [原创视觉与紧凑布局](qa/original-art-2026-09-19/README.md)
- [Android 手机操作](qa/ANDROID_MOBILE_FLOW.md)
- [背景与毛玻璃检查](qa/BACKGROUND_GLASS_REVIEW.md)和[背景与材质修正](qa/BACKGROUND_GLASS_FIX.md)
- [收藏、发现、评分图与每日追番](qa/BROWSING_SCORE_SHARING_2026-10-16.md)
- [收藏入口、分享二维码与浮层](qa/LIBRARY_CLOCK_MENUS_2026-10-01.md)
- [收藏统计与回顾](qa/collection-review/README.md)
- [我的回顶、时间文字与官网粉色](qa/PROFILE_TOP_PINK_2026-10-01.md)
- [条目、图标、通知、历史对比与字体](qa/UX_COMMUNITY_UPDATES_2026-10-01.md)
- [日常使用与更新体验（build 26）](qa/DAILY_FLOW_UPDATE_BUILD26.md)
- [追番打卡、目录与主页](qa/ACTIVITY_INDEX_PROFILE_2026-10-01.md)
- [M2 进度撤销与首页置顶](qa/M2_PROGRESS_AND_PINS.md)
- [M3 新番表列表视图](qa/M3_SCHEDULE_LISTS.md)
- [M5 收藏批量整理](qa/M5_LIBRARY_BATCH.md)
- [新番表日常操作](qa/SCHEDULE_DAILY_FLOW.md)
- [评分行情与追番页入口](qa/SCORE_QUOTES_HOME_SHORTCUTS.md)
- [新番表季度选番（build 27）](qa/SEASON_PICKER_BUILD27.md)
- [观看记录补录](qa/WATCHED_INTAKE_EXPERIENCE_2026-10-14.md)
- [打印工坊](qa/TIER_PRINT_WORKSHOP.md)

### 推荐与检索

- [发现页精细筛选](qa/DISCOVER_FILTERS.md)
- [M4 推荐反馈](qa/M4_RECOMMENDATION_FEEDBACK.md)
- [收藏、空间与抽番体验](qa/PROFILE_REVIEW_LOTTERY_2026-10-04.md)
- [BGE 中文语义检索基线](qa/SEMANTIC_BGE_BASELINE.md)和[中文混合检索验证](qa/SEMANTIC_HYBRID_VALIDATION.md)
- 研究工具入口见[推荐数据管线](../tool/recommend_dataset/README.md)和[语义检索原型](../tool/semantic_retrieval/README.md)。

### 发布、网站与综合审查

- [Android 发布前设备验收清单](qa/ANDROID_RELEASE_CHECKLIST.md)
- [长期体验改进整体验收](qa/OVERALL_ACCEPTANCE.md)
- [2.2.0+27 发布前检查](qa/RELEASE_2.2.0_BUILD27.md)
- [双源更新与断点续传](qa/UPDATE_MIRROR_2026-09-21.md)
- [官网 2.4.2 内容、下载与小屏体验](qa/WEBSITE_2.4.2_2026-10-02.md)
- [官网体验差异检查](qa/WEBSITE_PARITY_AUDIT_2026-10-21.md)
- [全仓缺陷与应用体验审计（2026-10-27）](qa/PROJECT_AUDIT_2026-10-27.md)，附 [UI 与交互](qa/audit-ux-2026-10-27.md)、[数据与会话](qa/audit-data-2026-10-27.md)及[服务端、网站与研究模块](qa/audit-services-2026-10-27.md)审计。
- [审计修复对照（2026-10-21）](qa/AUDIT_FIXES_2026-10-21.md)和[稳定性与复杂度复查](qa/STABILITY_AND_LEAN_REVIEW_2026-10-21.md)
- [项目理解与缺陷审查（2026-09-22）](qa/BUG_AUDIT_2026-09-22.md)，附[复现脚本与结果目录](qa/bug-audit-2026-09-22/)。
- 工作区整理记录见 [2026-10-14](qa/WORKSPACE_CLEANUP_2026-10-14.md) 和 [2026-09-19](qa/WORKSPACE_CLEANUP_2026-09-19.md)。

## 历史归档

- [v2.1.1 缺陷检查](archive/BUG_REVIEW-2.1.1.md)
- [功能体验与性能检查（2026-09）](archive/EXPERIENCE_REVIEW.md)
- [v1.5.0 代码审查](archive/CODE_REVIEW-1.5.0.md)
- [网站 D1 示例归档](archive/WEBSITE_D1_SCAFFOLD.md)

## 参考资料

- [Bangumi API 参考](reference/README.md)标明了早期 OpenAPI 快照的用途。

## 文档与证据保留

发行说明与对应 Git 标签一起长期保留。架构决策、复现材料、历史评审与 QA 验收记录按各自日期和版本解读，整理时保留正文、原始证据文件名及关联素材。

一次性日志、生成截图和打包中转目录保存在 Git 忽略的 `.dart_tool/` 等本地目录。需长期留存的验收证据保留记录中的原文件名。工作区清理工具会读取本目录下的 Markdown 内容以识别被引用的日志。维护方式见[工具说明](../tool/README.md)。
