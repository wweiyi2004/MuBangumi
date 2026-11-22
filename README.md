# MuBangumi

使用 Flutter 编写的第三方 Bangumi 追番与社区客户端，一套代码支持 **Android**、**Windows** 与 **iOS**。

- 项目主页：<https://wweiyi2004.github.io/MuBangumi/>
- 下载发布：[GitHub Releases](https://github.com/wweiyi2004/MuBangumi/releases) · [Gitee 国内镜像](https://gitee.com/wweiyi/mu-bangumi/releases)
- 当前版本：**v2.5.1+4035**（[发行说明](docs/releases/2.5.1.md) · [变更记录](CHANGELOG.md)）

> **非官方声明**：本项目为独立第三方客户端，与 Bangumi 番组计划官方无隶属关系。条目、收藏、章节与社区数据来自 [Bangumi](https://bgm.tv/) 与 [Bangumi API](https://github.com/bangumi/api)，历史评分曲线数据来自 [netaba.re](https://netaba.re/)。

## 核心功能

- **追番与收藏**：同步全类型收藏（动画 / 书籍 / 音乐 / 游戏 / 三次元），支持主页与卡片“点格子”、一键下一集及 10 秒撤销、完整收藏编辑、按条件筛选排序、批量整理、离线优先同步与本机快照、「搬进看过的番」。
- **发现、推荐与统计**：支持条目 / 角色 / 人物搜索、季度与年份筛选、官方每日放送、「番会荐」规则推荐、评分历史曲线/对比与口碑趋势榜、收藏统计与年度回顾（含图片分享与 JSON 导出）、公司事实档案、用户口味对比。
- **社区、动态与私信**：原生浏览超展开、小组与条目话题（含 BBCode 编辑、预览与本地草稿）、时光机动态与贴贴、原生日志、好友与二维码扫码、电波提醒、原生站内短信聊天（离线 FIFO 发送队列）、本地备注与内容屏蔽。
- **本地新番表与备份**：按星期编排季度新番、季度选番导入、单部番每周系统提醒、导出浅/深色 PNG 海报；支持八类本地数据 JSON 备份与冲突预览导入。
- **跨端体验与外观**：手机底栏与 Windows 宽屏侧栏自适应，支持深色 / 浅色 / 跟随系统、自定义背景图与分层毛玻璃、窄屏与大字体适配、应用内意见反馈。
- **实验性「番剧鉴赏 / 番键会」**：内置局域网服务或连接独立服务，支持 MuBangumi 原生与网页扫码入场、匿名评分短评、实时弹幕与整场汇总导出（不含音频，详见 [番键会说明](docs/BANJIAN.md)）。

## 安装与运行

### 1. 直接安装预编译包

- **Android**：前往 [GitHub Releases](https://github.com/wweiyi2004/MuBangumi/releases)（或 [Gitee 镜像](https://gitee.com/wweiyi/mu-bangumi/releases)）下载对应 CPU 架构或通用 APK（`MuBangumi-x.y.z-buildN-android*.apk`）安装即可。
- **Windows**：下载便携包 `MuBangumi-x.y.z-buildN-windows-x64.zip`，**解压到全新独立目录**后运行 `mubangumi.exe`。
  - 需系统具备 **Microsoft Edge WebView2 Runtime**（Windows 11 及较新 Windows 10 通常已预装）。
  - 个人数据库与缓存保存在系统用户目录；升级时请先退出旧版并解压到新目录，勿直接覆盖旧目录。
- **iOS**：当前不提供预编译安装包。最低支持 **iOS 14**，需在安装了 Xcode 的 macOS 环境中自行编译签名。

### 2. 从源码运行（开发环境）

维护工具链版本固定在 `tool/toolchain.json`（Flutter 3.44.7 / Dart 3.12），通过 `tool/toolchain.ps1` 自动解析项目本地 SDK，避免改动系统全局环境：

```powershell
. ./tool/toolchain.ps1
Invoke-MuFlutter -Arguments @('pub','get','--enforce-lockfile')

# Windows 运行
Invoke-MuFlutter -Arguments @('run','-d','windows')

# Android 运行（填入 flutter devices 显示的设备 ID）
Invoke-MuFlutter -Arguments @('run','-d','<device-id>')
```

更多环境准备、测试与全仓验证命令见 [CONTRIBUTING.md](CONTRIBUTING.md) 与 [tool/README.md](tool/README.md)。

### 3. 登录与账号配置

- **一键 OAuth 登录（构建注入）**：复制 `config/oauth.local.json.example` 为已被 Git 忽略的 `config/oauth.local.json`（回调地址需为 `http://127.0.0.1:43927/oauth/callback`），运行或构建时注入：

  ```powershell
  Copy-Item config/oauth.local.json.example config/oauth.local.json
  Invoke-MuFlutter -Arguments @('run','-d','windows','--dart-define-from-file=config/oauth.local.json')
  ```

  > 注意：内置 `client_secret` 会编入客户端，存在被提取滥用风险；公开仓库请仅通过 CI 密钥注入，勿将真实 Secret 写入源码。更稳妥的长期方案是自建后端换 Token。
- **备用登录**：登录页「其他登录方式与设置」支持填写自定义 OAuth 应用，或使用 [Bangumi 个人 Access Token](https://next.bgm.tv/demo/access-token)。
- **官网补充会话**：站内短信与部分小组网页功能使用经过身份核验的官网 Cookie，可在「我的 → 设置 → Bangumi 账号」统一管理。网站会话失效不会影响正常的 API 登录。

## 应用更新、热更新（Shorebird）与构建

### 1. 整包更新与双源下载

- 应用内会自动及手动检查 GitHub 与 Gitee 双源正式版，展示更新日志，并支持「下载更新 / 明天提醒 / 跳过此版本」。
- 自动匹配 Android ABI 或 Windows x64 便携包，支持断点续传与 SHA-256 完整校验。Gitee 镜像配置与限制见 [发布与镜像指南](docs/RELEASE_GUIDE.md)。

### 2. Shorebird 热更新（Dart 代码补丁）

应用集成 [Shorebird](https://shorebird.dev/) 用于 Android / Windows 的 **Dart 代码热更新**：

- `shorebird.yaml` 中配置 `auto_update: false`，由应用在启动或回前台时按需后台检查与下载，**下次完整启动时生效**，不中断当前使用。
- 只有通过 `shorebird release` 构建的基线安装包才能接收热补丁；普通 Flutter 构建不包含更新器。
- **适用边界**：仅限纯 Dart 代码改动。涉及原生代码、插件、Android 权限/签名、资源文件或 Flutter 引擎升级时，必须发布新的整包或新基线，不能仅发 Patch。
- 补丁专属公告使用 GitHub Prerelease，tag 格式为 `v<版本>+<构建号>-patch.<补丁号>`。

### 3. 正式构建与发布命令

请统一通过 `tool/build_release.ps1` 构建，不要手动拼接发布参数（完整门禁、签名配置与来源记录要求见 [AGENTS.md](AGENTS.md) 与 [发布与镜像指南](docs/RELEASE_GUIDE.md)）：

```powershell
# 普通 Flutter 正式整包（不含 Shorebird 更新器；需配置 android/key.properties 与 config/oauth.local.json）
./tool/build_release.ps1 -Target apk -UniversalApk
./tool/build_release.ps1 -Target appbundle
./tool/build_release.ps1 -Target windows

# Windows 便携包独立打包与安全校验
./tool/package_windows_release.ps1 -Version <x.y.z> -BuildNumber <N> -ProvenanceManifest <windows-provenance.json>
./tool/verify_windows_package.ps1 -ArchivePath <dist/MuBangumi-x.y.z-buildN-windows-x64.zip>

# Shorebird 新基线发布（真实上传须使用干净源码并附带 -VerificationReport 与 -AcceptanceReport；可先加 -DryRun 验证编译）
./tool/build_release.ps1 -Target apk -Shorebird -DryRun
./tool/build_release.ps1 -Target windows -Shorebird -DryRun

# Shorebird 热补丁（仅纯 Dart 改动，须精确指定已发布基线版本）
./tool/build_release.ps1 -Target apk -Patch -ReleaseVersion '<x.y.z+build>' -DryRun
./tool/build_release.ps1 -Target windows -Patch -ReleaseVersion '<x.y.z+build>' -DryRun
```

> 每次普通构建分离的调试符号保存在被忽略的 `release-symbols/` 目录，用于 `flutter symbolize` 还原崩溃堆栈，请私下备份，切勿附入公开安装包。

## 项目结构与文档

```text
lib/                      Flutter 主应用（core / features / models / navigation / state / screens / widgets）
packages/banjian_server/  番键会服务、共享协议模型与网页端（可嵌入或独立部署）
website/                  项目主页与反馈 Worker（React + vinext + Cloudflare Workers）
tool/                     构建、打包、验证脚本及 Python 推荐/语义检索研究原型
native-android/           Kotlin + Compose 原生实现（已冻结于 1.7.0，不随主线维护）
docs/                     精简活文档与发行说明
```

| 入口 | 用途 |
| --- | --- |
| [docs/README.md](docs/README.md) | 全部文档总导航 |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 应用分层约束、凭据域、离线同步与命令队列设计 |
| [docs/RELEASE_GUIDE.md](docs/RELEASE_GUIDE.md) | 平台冒烟、人工验收清单、打包安全与 Gitee 镜像 |
| [docs/BANJIAN.md](docs/BANJIAN.md) | 实验性番键会使用说明与验证边界 |
| [CONTRIBUTING.md](CONTRIBUTING.md) / [AGENTS.md](AGENTS.md) | 开发环境、校验工具与发布规则 |
| [SECURITY.md](SECURITY.md) | 安全报告流程与登录诊断说明 |

## 致谢、参考与版权声明

感谢以下项目、服务与社区，让 MuBangumi 的数据能力、跨端开发与产品体验成为可能：

| 项目 / 服务 | 用途与致谢 |
| --- | --- |
| [Bangumi 番组计划](https://bgm.tv/) | 条目、收藏、进度、社区与 OAuth 能力的核心来源 |
| [Bangumi API](https://github.com/bangumi/api) | 公开 OpenAPI 规范与接口文档 |
| [netaba.re](https://netaba.re/) | 条目历史评分、排名、收藏变化与口碑趋势公开数据 |
| [超合金组件格纳库](https://bangumi.tv/dev/garage) | 评分详情、好友观看状态、讨论高亮等体验灵感来源 |
| [ZCode](https://zcode.z.ai/en) | 项目主页首屏可交互演示的呈现参考 |
| [Flutter](https://flutter.dev/) | Android、iOS 与 Windows 跨端共享技术基础 |
| [Shorebird](https://shorebird.dev/) | 为支持平台提供 Dart 代码热更新能力 |

- 以上仅表示数据来源、技术使用或设计与功能参考，不代表任何官方合作、隶属关系或背书。
- Bangumi 条目、封面、评分、用户评论及第三方趋势数据的版权归原平台与对应创作者所有。
- 本项目所使用的第三方开源依赖及字体资源分别遵循其各自许可证（字体授权说明见 [assets/fonts/README.md](assets/fonts/README.md)）。
- 本仓库代码与原创素材的统一开源许可证尚待项目所有者最终明确，详见 [SECURITY.md](SECURITY.md)。
