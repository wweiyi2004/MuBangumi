# 文档导航

本目录只保留长期维护的“活文档”。历史 QA 验收笔记、阶段重构日志与过程截图保留在 Git 历史（提交 `85c03a0` 及更早版本），不再堆放在当前工作树中。

## 项目入口

| 文档 | 内容 |
| --- | --- |
| [README.md](../README.md) | 软件介绍、安装方式、登录配置、热更新与致谢声明 |
| [CONTRIBUTING.md](../CONTRIBUTING.md) | 固定工具链、本地环境准备与全仓验证命令 |
| [AGENTS.md](../AGENTS.md) | 仓库维护红线、构建与发布/补丁标准流程 |
| [CHANGELOG.md](../CHANGELOG.md) | 逐版本变更记录 |
| [SECURITY.md](../SECURITY.md) | 漏洞报告、登录诊断数据与安全注意事项 |

## 核心文档

| 文档 | 内容 |
| --- | --- |
| [ARCHITECTURE.md](ARCHITECTURE.md) | 分层约束、账号与会话边界、离线同步、命令队列与模块入口 |
| [RELEASE_GUIDE.md](RELEASE_GUIDE.md) | 平台冒烟、真机/真实账号验收、Windows 打包安全与 Gitee 镜像 |
| [BANJIAN.md](BANJIAN.md) | 实验性「番剧鉴赏 / 番键会」使用方式、架构与验证边界 |
| [releases/2.5.1.md](releases/2.5.1.md) | 当前正式版（v2.5.1+4035）发行说明 |
| [reference/bgm_v0.yaml](reference/bgm_v0.yaml) | 早期 Bangumi OpenAPI v0 参考快照（实际协议以官方与源码为准） |

## 子模块说明

- 工具与验证脚本：[tool/README.md](../tool/README.md)
- 番键会独立服务端：[packages/banjian_server/README.md](../packages/banjian_server/README.md)
- 项目主页与反馈 Worker：[website/README.md](../website/README.md)
- 推荐与语义检索研究模块：[tool/recommend_dataset/README.md](../tool/recommend_dataset/README.md)、[tool/semantic_retrieval/README.md](../tool/semantic_retrieval/README.md)
- 原生 Android 冻结原型（1.7.0）：[native-android/README.md](../native-android/README.md)
