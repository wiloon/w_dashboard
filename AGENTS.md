# AGENTS.md — w_dashboard AI 协作指南

> 本文件供任何 AI 编码助手在本仓库工作时阅读。**动手写代码前，先读完本文件与 `docs/`。**
> 与人类协作时请用简体中文回复——**这只针对对话与文档，应用 UI 一律英文**（见下方核心约束 8）。

## 项目是什么

w_dashboard 是一个**纯本地原生桌面应用**，在每台主机上独立运行。它展示**本机**的状态：

1. Git 仓库同步状态（未提交 / 未 push / 需 pull / 分叉）
2. chezmoi 配置同步状态
3. 多时区时间
4. 天气（Open-Meteo）

并内置一个常驻桌面小工具：

5. 番茄钟（专注 / 休息计时，时段结束闪烁托盘/菜单栏图标，见 ADR-012 / SDD §11）

以及一个`Network`标签页：

6. 网络健康（本机所连网络的延迟 / 丢包 / 抖动、Captive Portal、Wi-Fi 信息、手动测速，见 ADR-014 / SDD §12；macOS 先落地）

三个目标平台各自用最地道的原生技术实现：**Linux**（Rust + Slint）、**macOS**（Swift + SwiftUI）与 **Windows**（C# + .NET 10 + WinUI，见 ADR-015）。
**各端不共享代码、不使用 FFI**；靠同一份规格 + 测试向量保证行为一致。

## 工作模式：规格驱动 + AI 生成（最重要）

本项目以**规格为单一事实来源（SSOT）**，代码是规格的可再生产物（见 ADR-008、ADR-002）：

- **改代码前先读规格**；**涉及行为的变更，先改规格（ADR/SDD）+ 测试向量，再让各端各自同步实现**。
- 各端（`app-linux` / `app-macos` / `app-windows`）是三套独立实现，**禁止在它们之间共享二进制/库或引入 FFI**。
- 一致性的权威闸门是 `docs/test-vectors/`：各端的解析与派生逻辑都必须通过同一份用例。

## 必读文档（事实来源）

| 文档 | 内容 |
|------|------|
| `GLOSSARY.md` | 术语表（词汇的规范定义，不含实现细节） |
| `docs/architecture/` | 架构决策记录（ADR），解释"为什么这么定" |
| `docs/sdd.md` | 软件设计文档，定义"做成什么样"（数据模型 / 逻辑接口 / 派生规则 / 测试向量） |
| `docs/task-spec.md` | 实现任务拆解，定义"按什么顺序做"与验收标准 |
| `docs/test-vectors/` | 语言无关的行为契约，各端测试共享 |

**冲突时以 ADR 为准。** 若实现需要偏离 ADR/SDD，先更新对应文档（含理由），再改代码——不要让代码与文档悄悄分叉。

## 核心约束（最容易被违反，务必遵守）

1. **不引入后端 / 数据库 / 网络服务**（天气、网络探测 / 测速直接调公网端点除外）。见 ADR-001。"上报到服务端"是未来演进，当前不做。
2. **规格是唯一事实来源**：git/chezmoi/天气/配置的逻辑由 SDD 定义；各端各自实现，**不得**让任一端的代码成为其他端的"真相"。见 ADR-002/008。
3. **各端一致靠测试向量**：解析与派生（git porcelain、`RepoState`、chezmoi status、weather JSON、WMO 映射）必须通过 `docs/test-vectors/` 的同一份用例。改了行为就要改向量。
4. **以只读为主，写操作严格受限**：git 写操作只做三个显式的安全同步按钮——`pull --ff-only` / `push` / `fetch`（见 ADR-011、SDD §7.5）。**不做** commit / 非 ff 的 merge / rebase / 冲突解决 / stash / `push --force`，也不替用户执行 chezmoi apply。
5. **git/chezmoi 通过子进程调用**（复用用户凭据），不用 `git2`/`gix`/`LibGit2Sharp`。优先 `--porcelain` 等机器可读格式。见 ADR-003。
6. **单项失败不拖垮整体**：`collect_snapshot` 永远返回快照，失败信息落到对应字段的 `error`，UI 局部降级。
7. **采集层与 UI 分层**：每端内部把"采集逻辑"与"UI"解耦；异步/线程调度归 UI 层（Rust 后台线程、Swift `Task`/`DispatchQueue`、C# `Task` + `DispatcherQueue`）。
8. **应用 UI 语言一律英文**：各端所有用户可见文案——窗口 / 标签页 / 按钮 / 表头 / 状态文字 / 提示 / 系统通知 / 托盘菜单 / tooltip / `Info.plist` 权限说明，以及**内置缺省配置值**（如探测目标的 `label`）——都用英文。文档（ADR / SDD / task-spec / CONTEXT）用简体中文撰写，但在规格里写 UI 文案时**直接写英文原文**（如 `[ Dashboard | Network ]`），不要写中文再让实现去翻译。用户在配置文件里自己写的值（如中文 `label`）原样显示。**唯一例外：农历日期只用中文**（如 `丙午年 十月廿六`，SDD §9.3），农历译成英文没有意义。

9. **时间口径统一用显示时区**：应用里展示给用户的任何时刻都按配置 `general.display_timezone`（缺省 `Asia/Shanghai`）格式化，**不得**按系统时区；唯一例外是时钟模块的副时钟（各按自己的 `tz`）。新增展示时间的地方也要遵守。见 ADR-017、SDD §9.4。

## 仓库结构

```
app-linux/            # Rust + Slint：完整独立实现
app-macos/            # Swift + SwiftUI：完整独立实现
app-windows/          # C# + .NET 10 + WinUI：完整独立实现（ADR-015）
docs/                 # ADR / SDD / task-spec / test-vectors
config.example.toml   # 配置模板（各端共用同一格式）
```

配置路径（各端一致）：`$XDG_CONFIG_HOME/w_dashboard/config.toml`，回退 `~/.config/w_dashboard/config.toml`（Windows 上 `~` = `%USERPROFILE%`，见 SDD §4）。

## 工作约定

- **实现顺序**：先做规格与测试向量（M0–M1），再让各端各自实现（M2/M3/M11，可并行），最后一致性打磨（M4）。见 task-spec 里程碑。
- **测试**：各端的解析与状态派生必须用 `docs/test-vectors/` 跑契约测试；真实联网/调命令只做少量 e2e 冒烟。
- **行为变更流程**：改 SDD（§5 模型 / §7 派生规则）→ 改 `docs/test-vectors/` → 各端各自同步实现并跑通向量。
- **联网与子进程调用**：一律设超时与失败降级，不得无限阻塞 UI。
- 不要新增"非目标"功能（见 SDD §14）：跨机汇总、Web 端、历史/告警、多用户/鉴权、共享 core/FFI。
