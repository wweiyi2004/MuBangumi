# 发布、验收与双平台镜像指南

完整的发布门禁与操作步骤以 [AGENTS.md](../AGENTS.md) 为准。本文汇总自动化冒烟、人工账号验收清单、Windows 打包安全红线以及 Gitee 双平台镜像配置。

## 1. 自动化验证与平台冒烟

始终通过固定工具链运行验证，并以 `.dart_tool/verification/<run>/results.json` 作为结果依据：

```powershell
# 快速验证（Dart/Server/Website/Python/Tools 静态检查与单元测试）
./tool/verify_all.ps1 -Mode Quick

# 完整验证 + Windows 原生安全存储/SQLite/WebView 冒烟
./tool/verify_all.ps1 -Mode Full -WindowsSmoke

# 完整验证 + Android 专用测试设备/模拟器原生插件冒烟
./tool/verify_all.ps1 -Mode Full -DeviceId <device-id>
```

- 自动化冒烟使用独立入口和合成数据，不访问真实账号，也不能替代真机/真实账号人工验收。
- iOS 编译由 macOS CI 单独负责；未执行的平台或人工项必须如实保留在报告中，不得标为通过。

## 2. 真机与真实账号人工验收

Shorebird 正式上传（基线或补丁）前，需具备**最近 7 天内**且与发布源码指纹一致的 `Full` 验证报告及人工验收报告。普通正式版若有未完成的真机项，须在对应发行说明中如实写明缺口。

1. 获取干净源码身份：

   ```powershell
   python tool/release_provenance.py identity --root .
   ```

2. 复制 `tool/qa/acceptance.example.json` 到被忽略的 `.dart_tool/acceptance-<platform>.json`，仅将实际通过项填为 `passed`：

| 检查项 | 通过条件 |
| --- | --- |
| `oauth_login` | 完成官方 OAuth 授权；账号核对正确；进入私信与小组无异常重复验证 |
| `saved_session` | 完全退出重开后可恢复已登录会话；断网仍保留账号与本地缓存 |
| `session_expiry` | 网站会话失效时提示补充验证，正常 API 登录不被连带清除 |
| `website_challenge` | 遇到真实人机验证时可人工完成，不会提前返回，回到业务可重试 |
| `network_recovery` | 断网/切网恢复后刷新正常，草稿与待同步队列保留 |
| `foreground_resume` | 输入中途切后台再回来，草稿不丢失且不被迟到请求覆盖 |
| `account_switch` | 切号期间的旧请求完成时，不以新账号重放旧写入或串显旧私信 |
| `pm_delivery` | 向专用测试收件人发信并核对回执；结果未知时不自动重发 |
| `group_write` | 在专用测试小组发帖/回复；权限失败可解释，验证后输入保留 |

> 验收证据只记录版本、补丁号、OS/WebView 大版本和场景结果，绝不写入 Token、Cookie、密码或私信正文。

## 3. 打包安全红线与符号保管

- **禁止本地脏数据混入安装包**：历史上曾因未隔离打包导致 Windows 便携包夹带本地开发 SQLite 文件。现在所有 Windows 分发包必须经 `tool/package_windows_release.ps1` 在独立暂存目录打包，并经 `tool/verify_windows_package.ps1` 检查（自动拦截数据库文件头、WebView 用户目录、凭据文件、异常路径和符号链接）。
- **版本命名规范**（供应用内更新器自动识别与校验）：
  - Android：`MuBangumi-x.y.z-buildN-android.apk`（通用包）或 `MuBangumi-x.y.z-buildN-android-<abi>.apk`
  - Windows：`MuBangumi-x.y.z-buildN-windows-x64.zip`
- **调试符号**：普通构建自动分离调试符号到被忽略的 `release-symbols/`，须与 `provenance.json` 一同私下备份，严禁上传至公开 Release。
- **Shorebird 收据**：真实执行 Shorebird Release 或 Patch 后，必须按 [AGENTS.md](../AGENTS.md) 调用 `tool/release_provenance.py release-receipt` / `patch-receipt` 记录服务端返回的真实 ID 与补丁号。

## 4. Gitee 双平台镜像与断点续传

GitHub 是主发布源，Gitee（默认 `wweiyi/mu-bangumi`）同步主分支、标签与同一份构建产物。镜像不可用时应用和官网自动回退到 GitHub。

### 首次配置（GitHub Actions）

在 GitHub 仓库 **Settings → Secrets and variables → Actions** 中配置：
- Variable `GITEE_REPOSITORY`：`用户名/仓库名`（不含域名与 `.git`）
- Variable `GITEE_USERNAME`：有推送权限的 Gitee 登录用户名
- Secret `GITEE_TOKEN`：具备仓库推送与 Release 权限的私人令牌（严禁写入源码或客户端）

推送代码与标签后，先创建并完善 GitHub Draft Release（确保所有资产附带 SHA-256），再正式发布，由工作流同步到 Gitee。若 Actions 访问 Gitee API 受限，可在本机运行：

```powershell
./tool/publish_gitee.ps1 -Tag 'vx.y.z+build' -DryRun
./tool/publish_gitee.ps1 -Tag 'vx.y.z+build'
```

### 镜像限制与客户端行为

- **同字节分发**：每个版本只构建一次，GitHub 与 Gitee 分发完全相同的字节，不覆盖已有同名资产。
- **100 MB 附件上限**：脚本以 100,000,000 字节为阈值；超限文件跳过 Gitee 上传并保留 GitHub 下载，不阻塞其他平台资产发布。
- **客户端双源续传**：更新检查同时查询双源并采纳较新版本；下载支持“自动 / 国内源 / GitHub”选择、暂停恢复与重启续传，仅当大小与 SHA-256 一致时才共享进度。若某源忽略 `Range` 请求头，自动模式会切换另一源或安全重下，完整校验 SHA-256 后才交由系统安装或打开目录。
- **构建时指定或禁用镜像**：使用 `./tool/build_release.ps1 ... -GiteeRepository 'owner/repo'`；传 `--dart-define=GITEE_REPOSITORY=` 可禁用镜像。
