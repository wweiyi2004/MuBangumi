# 开发与维护工具

| 位置 | 用途 |
| --- | --- |
| `toolchain.json`、`toolchain.ps1`、`setup_workspace.ps1` | 固定工具版本、选择本地 SDK 和安装带哈希的依赖 |
| `verify_all.ps1` | 快速/完整验证与 JSON 结果，失败返回非零退出码，标记未运行平台 |
| `lock_python.ps1` | 从各 requirements.in 生成完整哈希锁文件；`-Upgrade` 用于受控升级 |
| `release_provenance.py` | 源码指纹、工具版本、验证/人工验收校验、产物哈希与补丁回执 |
| `build_release.ps1` | Flutter / Shorebird 构建与产物检查 |
| `package_windows_release.ps1` | 只打包允许分发的 Windows 运行文件；成功后自动移除自己的中转目录，`-KeepStaging` 可保留诊断副本 |
| `verify_windows_package.ps1`、`windows_package_safety.ps1` | Windows 包路径、运行数据与隐私检查 |
| `verify_repository_privacy.ps1`、`verify_architecture.py` | 仓库敏感文件与架构边界检查 |
| `qa/` | 可重复执行的服务、浏览器、原生备份等验证工具 |
| `tests/` | 构建、打包和清理脚本的回归检查 |
| `maintenance/` | 定向维护操作；阅读具体脚本说明后运行 |
| `recommend_dataset/`、`semantic_retrieval/` | 推荐数据与语义检索原型，不属于可丢弃的构建草稿 |

完整维护入口见 [CONTRIBUTING.md](../CONTRIBUTING.md)。`build_release.ps1 -AllowDirty` 只允许本地普通构建；Shorebird 上传必须使用干净源码，并提供最近 7 天内、匹配源码指纹的完整验证与人工验收记录。`-DryRun` 可以验证未提交改动，但不构成正式发布验收。

Windows 的 `Invoke-MuNpm` 为本次调用临时生成 npm/npx 入口，保证嵌套脚本也使用固定 Node，避免全局 `npm.cmd` 改用其旁边的 `node.exe`。调用结束恢复环境并清除入口；统一验证包含嵌套运行、失败退出码、环境恢复和验证码桥接回归。

Windows 本地可运行 `./tool/verify_all.ps1 -Mode Full -WindowsSmoke`，追加独立入口的安全存储、SQLite 和 WebView 冒烟。未运行的移动设备/iOS 构建及人工验收仍单独列出，不因本地冒烟通过而消失。

普通 Flutter 发布使用 `./tool/build_release.ps1 -Target apk -VerificationReport <results.json>` 生成按 CPU 架构区分的 APK。加 `-UniversalApk` 可另行生成通用包。两种包使用相同的逻辑构建号作为 Android versionCode，后续更高构建号可跨包型覆盖升级。应用内更新优先选择与设备 ABI 匹配的包，并以通用包兜底。分发时沿用 AGENTS.md 中的文件名。

Windows 打包必须提供 `-Version`、`-BuildNumber` 和 `-ProvenanceManifest`，例如 `./tool/package_windows_release.ps1 -Version 2.5.0 -BuildNumber 4034 -ProvenanceManifest <Windows构建的provenance.json>`。脚本精确核对 exe 构建号，输出带 build 号的 ZIP，并把最终 ZIP 追加到来源记录；不接受脏源码或缺少完整验证的构建来源。

`verify_all.ps1 -Areas` 会记录跳过的区域；正式来源门禁要求五个区域均执行，不能把局部 Full 当成整仓证据。平台 build 检查为 debug，Release 构建和签名另行验证。Python 必需套件统一通过 `run_unittests.py` 执行，0 测试返回失败。

正式 Shorebird release 的 CLI 成功之后，来源状态为 `awaiting-release-receipt`；核对真实远端 release ID 后，执行 `release_provenance.py release-receipt --manifest <记录> --release-id <真实ID> --version <完整版本>` 保存回执。补丁仍使用单独的 patch-receipt；测试夹具中的模拟记录不构成发布验收。

普通 Release 构建先校验锁文件并按 Release 模式刷新插件注册代码，再用 `--no-pub` 编译，避免之前的 Debug/集成测试注册器引用仅在开发环境可用的插件。准备过程中锁文件变化会阻止编译。

普通 Flutter、Shorebird Release / Patch、原生 CI 和 Full 调试构建都会传入正式 `MUBANGUMI_FEEDBACK_URL`；直接使用其他 Flutter 构建命令时，需要按 `website/README.md` 的地址显式添加对应 `--dart-define`。

分发构建使用独立、干净的已提交检出及通用临时构建盘符；保持验证过的源码文件内容与锁文件不变。Flutter 自动生成的 Dart 注册器也可能在二进制中保留构建路径，仅分离调试符号并不足以消除它。最终 Windows ZIP 必须通过内容扫描，凭据配置只在被忽略的本机构建目录使用。

## 清理本地中间产物

在仓库根目录使用 PowerShell：

```powershell
# 默认只预览，清单写入 .dart_tool/cleanup-时间.json
./tool/maintenance/clean_workspace.ps1 -IncludeTestCache

# 核对后执行；省略 IncludeTestCache 会保留测试编译缓存
./tool/maintenance/clean_workspace.ps1 -Apply -IncludeTestCache
```

日常清理范围限于：`windows-package-<GUID>` 打包中转副本、pytest 缓存、可选的 Flutter 测试内核缓存、超过两天且未被 Markdown 文档引用的中间日志。日志中的 release / shorebird / semantic 前缀保留。一次性代码修改脚本需单独核对是否已完成、是否还有引用，不由日常清理自动删除。

脚本拒绝清理越界路径、链接、Git 跟踪文件、含隐私数据的打包副本或正在运行的中转程序。SDK、模拟器、虚拟环境、模型缓存、安装包、视频、调试符号、数据库和配置文件均不在清理范围内。清理测试内核后，下次测试会重新编译，首次启动可能更慢。

不要按 `draft`、`backup` 等文件名全局删除：`lib/` 和 `test/` 下的草稿、备份文件通常是应用功能与测试源码。
