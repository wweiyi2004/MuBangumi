# MuBangumi 项目主页

这是 MuBangumi 的独立项目主页，使用 React、vinext 和 Cloudflare Workers 构建。它与仓库根目录的 Flutter 应用互不影响，可以单独开发和发布。

首屏包含一个纯前端的可交互产品演示：可以切换首页、收藏、发现和社区，选择番剧并推进观看进度。演示数据只存在于当前页面，不会连接或修改真实的 Bangumi 账号；默认不自动切页，章节格子、下一集和演示收藏使用同一份进度。

下载区明确提供 2.5.1 Android 通用 APK / Windows x64 ZIP，iOS 标为暂无安装包。问答区说明安装升级、账号与本地数据范围、整包更新和反馈；Gitee 是可能延迟的镜像入口。键盘可以跳过导航，手机端保留非官方声明。

## 本地运行

使用 `.node-version` 指定的 Node.js 22.23.2，与 CI 一致。主工程不再安装未使用的 Drizzle/D1 示例依赖；原模板保留在 `docs/archive/WEBSITE_D1_SCAFFOLD.md`。

```powershell
cd website
npm ci
npm run dev
```

浏览器打开 `http://localhost:3000`。

## 验证构建

```powershell
npm run check
npm run audit:security
npx playwright install chromium
npm run test:browser
```

`check` 依次运行 lint、类型检查、Workers 环境下的 SSR 检查和静态导出测试。浏览器测试在桌面和手机视口验证进度、筛选、贴贴、话题预览和横向溢出；只访问本地静态文件。

## 依赖安全修复

`overrides` 将 `sharp` 固定到 0.35.5、`source-map-js` 固定到 1.2.2，分别修复 [librsvg 漏洞](https://github.com/advisories/GHSA-wq5f-xc86-pv6w)和[索引 source map 拒绝服务漏洞](https://github.com/advisories/GHSA-68fv-2mgg-jv7q)。

`braces` 的[递归栈溢出漏洞](https://github.com/advisories/GHSA-vfj7-8cjw-p6xm)尚无正式修复版。当前临时采用上游待合并的 [PR #78](https://github.com/micromatch/braces/pull/78)，固定提交 `97308a01d091b211cf015314a2d0696da28a5392` 的 HTTPS 源码包与完整性校验值；它限制字符串解析及调用方提供 AST 的递归深度。此补丁保留原来的 `3.0.3` 版本号，原始 npm 审计仍会列出该告警及其依赖链。

React、React DOM 和 RSC 同步使用 19.2.9，覆盖 [RSC 安全公告](https://github.com/advisories/GHSA-xqc2-xf4c-x3h3)。`npm ci` 的 postinstall 会为锁文件中的每一份 picomatch 安装 [重复 extglob 安全公告](https://github.com/advisories/GHSA-fc5q-39xc-vjpf) 对应的本地补丁。安装脚本先检查原始解析器的 SHA-256，再调整产生重复正则量词的分支。

字体渲染依赖使用 `fflate` 0.7.5，覆盖 [ZIP64 解析安全公告](https://github.com/advisories/GHSA-px8p-9vwx-vf98)。

`audit:security` 验证实际安装的解析器与固定源码加补丁后的字节一致，并保留完整的原始 npm 报告。只有与已验证补丁匹配的公告及完全由它们导致的告警可以标记为已缓解。缺失补丁、新的 high/critical 公告以及不明依赖链都会使检查失败。

上游发布正式修复版后，应改用正式 npm 包，并一并移除这个临时补丁清单和专用审计判断，保留攻击回归。补丁没有覆盖库的所有资源耗尽风险，不能据此认定任意 glob 或 AST 输入均安全。

GitHub Pages 静态版本使用：

```powershell
npm run test:pages
```

静态文件会生成到 `dist/client/`，并由仓库的 GitHub Actions 工作流自动发布。

## 修改位置

- `app/page.tsx`：主页内容和区块结构
- `app/ProductDemo.tsx`：首屏产品演示的状态和点击交互
- `app/release.ts`：下载区的当前版本号与安装包直链，发布新版本时同步更新
- `app/globals.css`：配色、布局、响应式样式和页面动效
- `app/layout.tsx`：页面标题、描述和社交分享信息
- `public/favicon.svg`：项目图标
- `public/og.png`：社交平台分享封面

下载区直接链接当前版本的 Android APK 与 Windows ZIP，“全部版本”和源码按钮分别指向 GitHub Releases 与仓库首页。

页面底部的“参考与致谢”区块记录了项目实际使用的数据来源、技术项目、功能灵感和网页呈现参考；新增来源时应同步维护该区块，并继续保留非官方声明。

## 应用内反馈

`worker/feedback.ts` 提供 `POST /api/feedback`，校验内容后通过 Resend 发送纯文本邮件。Cloudflare Email Routing 只负责把接收地址转发到作者邮箱，不需要数据库。

本地开发时复制 `.dev.vars.example` 为 `.dev.vars`，填入 `RESEND_API_KEY`、`FEEDBACK_FROM` 和 `FEEDBACK_TO`。生产环境在 Cloudflare Worker 的 Variables and Secrets 中配置同名项，其中 API Key 必须使用 Secret。不要把密钥写入 Flutter 或提交 `.dev.vars`。

Resend 发信域名需先完成 DNS 验证。正式接口为 `https://mubangumi-homepage.2844938982.workers.dev/api/feedback`；`tool/build_release.ps1`、原生 CI 和 Full 调试构建会自动传入对应的 `--dart-define=MUBANGUMI_FEEDBACK_URL=...`，直接执行其他 Flutter 构建时需自行添加该参数。GitHub Pages 静态站点不提供此 API。建议在 Cloudflare 对该路径的 POST 请求设置同一 IP 每 10 分钟最多 5 次的限流规则。
