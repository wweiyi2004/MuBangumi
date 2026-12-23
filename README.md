# MuBangumi v3（格间 · Koma 轻量重构版）

> 把番组计划，折进掌心的一格光影。  
> 专注移动端（**Android / iOS**）的轻量高颜值 Bangumi.tv 第三方客户端 —— 沿用 `com.wweiyi.mubangumi` 包名，支持从 MuBangumi v2.x 平滑升级与数据自动迁移。

## 核心亮点

- **轻盈视觉与流畅动效（Koma 新基底）**：樱粉 / 晴空 / 抹茶 / 紫藤主题、浅色 & 深色模式、悬浮液态毛玻璃 5 Tab 底栏、Mochi 矢量加载动效、X 风格条目分享工坊、多语种字体工坊（支持导入本地 `.ttf/.otf`）。
- **离线优先点格子 + 10 秒撤销**：
  - 统一单文件 SQLite 数据库（`mubangumi_v3.sqlite`，合并旧版 7 库），自动缓存收藏与章节快照，弱网/断网照常查看与点格子，联网后 600ms 防抖自动补传。
  - 点击格子或 `+1 话` 立即弹出底部毛玻璃 **10 秒撤销条**，误点一键回滚。
- **本地新番表 + RSS 追番订阅 + Android 桌面小组件**：
  - 按季度与星期编排本地新番表，一键导入 Bangumi 每日放送，支持单番每周本地推送提醒。
  - 内置 GBK/UTF-8 自动解码的 RSS 2.0 / Atom 订阅器与词边界关键词匹配，自动同步未读数与今日排期至 **Android 桌面小组件**（点击直达 `mubangumi://schedule`）。
- **截图识番（Trace.moe）**：发现页搜索栏一键进入，支持相册/拍照识番、竖屏截图自动画中画裁切，并精准关联跳转 Bangumi 条目。
- **安全凭据隔离与防重复私信**：
  - API Bearer Token 与官网 Cookie 严格分域，仅存系统安全存储（自动清理旧版明文残留）。
  - 站内私信使用 SQLite FIFO 发件箱，发送与清草稿同事务落库，网络超时/结果不明标记为“结果待确认”绝不盲目重发。
- **社区草稿、备注屏蔽与兼容旧版备份**：
  - 支持本地用户备注与内容屏蔽（时光机自动过滤）。
  - 100% 兼容 MuBangumi v2.x `mubangumi-backup` v1 JSON 备份格式（带 SHA-256 校验），升级启动时也会自动静默导入旧版 `mubangumi_*.sqlite`。
- **Shorebird 热更新 + GitHub/Gitee 双源断点续传**：
  - 集成 Shorebird Dart 热补丁（`auto_update: false`，静默下载、下次重启生效，不强杀应用）。
  - 整包更新自动支持 GitHub Releases 与 Gitee 国内镜像双源切换、HTTP Range 字节级断点续传与 SHA-256 校验。

## 开发与构建

```powershell
# 架构边界检查 + 静态分析 + 全量测试
python tool/check_arch.py --self-test
flutter analyze
flutter test

# 正式 Android APK 构建（支持分 ABI 与 Shorebird）
./tool/build_release.ps1 -Target apk -SplitPerAbi
./tool/build_release.ps1 -Target apk -Shorebird -DryRun
```

> 正式签名请复制 `android/key.properties.example` 为 `android/key.properties` 并填入密钥信息（已加入 `.gitignore`）。
