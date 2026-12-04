# w_dashboard 实现任务拆解（Task Spec）

> 本文档把 [SDD](sdd.md) 拆解为可独立交付、可验收的任务，供分阶段实现（由 AI 依据规格生成各平台代码）。
>
> 顺序原则（见 ADR-002 / ADR-008）：**先把规格与测试向量做扎实，再让各端各自原生实现并行展开**；
> 每端内部先做"采集层并通过共享测试向量"，再做 UI。各端不共享代码，靠同一份测试向量保证一致。
>
> M0–M4 是初始交付的里程碑；此后每一次影响行为或体验的变更，同样按"先改 ADR/SDD，再各端实现"追加为新的里程碑（M5 起）。
> M2–M10 写于只有 Linux / macOS 两端的阶段，其中的"两端"保持原样作为历史记录；M11 起新增 Windows 端（ADR-015），
> 之后的行为变更里程碑须覆盖三端。

## 里程碑总览

| 里程碑 | 目标 | 依赖 |
|--------|------|------|
| M0 | 脚手架与文档基线 | — |
| M1 | 行为契约 / 测试向量集（语言无关） | M0 |
| M2 | app-linux（Rust + Slint）完整实现 | M1 |
| M3 | app-macos（Swift + SwiftUI）完整实现 | M1 |
| M4 | 两端一致性核对与打磨 | M2, M3 |
| M5 | 刷新体验：仓库增量刷新 | M2, M3 |
| M6 | 仓库同步操作：Pull / Push / Fetch 按钮 | M2, M3 |
| M7 | 单行手动刷新按钮 | M5, M6 |
| M8 | 番茄钟：面板 + 闪烁托盘/菜单栏图标 | M2, M3 |
| M9 | 顶部「当下（Now）」区：番茄钟 + 时钟合并 / 环形进度（macOS 先落地，Linux 待跟进） | M8 |
| M10 | 网络健康：延迟 / 丢包 / 抖动 / Captive / Wi-Fi 信息 + 手动测速（macOS 先落地，Linux 待跟进） | M3 |
| M11 | app-windows（C# + .NET 10 + WinUI）：对齐 macOS 当前功能的完整实现 | M1, M5–M10 的规格 |
| M12 | 番茄钟提醒加强：再提醒 + 休息结束响铃 + macOS 胶囊式菜单栏提醒 / Dock 角标（macOS 先落地，Linux / Windows 待跟进） | M8 |
| M15 | 显示时区 `general.display_timezone`（ADR-017）+ 第三轮 UI 打磨：相对更新时间、正文字体时间、按钮对齐、统一内边距、区间条限宽、风的 hover 说明（macOS 先落地，Linux / Windows 待跟进） | M14 |
| M14 | Dashboard 改版（含第二轮打磨：绝对温度色标、降水雨 / 雪图标、副时钟竖排）：Repos 移入标签页（带需关注计数）、番茄钟环内状态 + 大号主按钮、主时钟完整日期 + 农历、天气"今天 / 未来"分区与逐日行（macOS 先落地，Linux / Windows 待跟进） | M13 |
| M13 | Dashboard 打磨：天气重试、今日概况（最高/最低、体感、风）与未来 N 天、出错降级文案、主时钟放大、番茄钟主按钮放大（macOS 先落地，Linux / Windows 待跟进） | M3, M9 |

> **M2、M3、M11 可并行**（都只依赖 M1 与对应规格）。各端各自独立实现全部逻辑与 UI，互不依赖。

---

## M0 — 脚手架与文档基线

- **T0.1** 初始化目录结构（`app-linux/`、`app-macos/`、`docs/test-vectors/`、`config.example.toml`）。
- **T0.2** 编写 `config.example.toml`（依 SDD §4 全字段 + 注释）。
- **T0.3** 顶层 `README.md`：项目简介、文档索引、两端构建入口占位。
- **验收**：目录与文档齐备；`config.example.toml` 字段与 SDD §4 一致。

## M1 — 行为契约 / 测试向量集（先行，语言无关）

> 这是保证两端一致的权威来源（SDD §10）。必须先于两端实现完成，且两端实现都要引用它。

- **T1.1** `git-porcelain/`：构造若干 `status --porcelain=v2 --branch` 文本样本 → 期望 `RepoStatus`。覆盖：有/无 upstream、detached、ahead/behind、staged/modified/untracked/conflicted、ignored 不计数。
- **T1.2** `repo-state/`：覆盖 SDD §7.2 决策表**每一行 + 边界**（如 Dirty 与 Diverged 同时成立时取 Dirty；干净无 upstream 取 NoUpstream）。
- **T1.3** `chezmoi-status/`：`chezmoi status` 文本样本 → 期望 `ChezmoiEntry[]`。
- **T1.4** `weather-json/`：Open-Meteo `forecast` JSON 样本（正常 / 缺字段 / 空 daily）→ 期望 `WeatherReport`（含降级表现）。
- **T1.5** `wmo-codes`：WMO weather_code → 文案 完整映射表（两端共同引用）。
- **T1.6** 约定向量文件格式（统一 `{ input, expected }`）并在 `docs/test-vectors/README.md` 说明如何被两端加载。
- **验收**：向量覆盖 §7 全部规则与关键边界；格式清晰、可被任意语言读取。

## M2 — app-linux（Rust + Slint）

> 完整独立实现；不依赖任何共享 core。

### M2a 采集层

- **T2.1** 工程脚手架与依赖（slint + slint-build、serde、toml、reqwest(blocking) 或等价、serde_json、chrono/time 等）。
- **T2.2** 数据模型（SDD §5 全部类型，Rust 原生 struct/enum）。
- **T2.3** 配置加载（SDD §4：`~`/env 展开、默认值、字段校验、可读错误）。
- **T2.4** 子进程封装（cwd/参数/超时/捕获输出/区分"命令不存在"与"非零退出"）。
- **T2.5** git 采集与解析（SDD §7.1）+ `RepoState` 派生（§7.2）。
- **T2.6** chezmoi 采集（SDD §7.3）。
- **T2.7** 天气采集（SDD §7.4：geocoding + forecast + WMO 映射 + 降级）。
- **T2.8** `collect_snapshot` 聚合 + `check_environment`（单项失败不拖垮整体）。
- **测试**：**加载 `docs/test-vectors/` 跑契约测试**（porcelain/repo-state/chezmoi/weather 全过）；配置与子进程封装的单测；少量 e2e 冒烟（临时 git 仓库）。

### M2b UI

- **T2.9** 四分区 UI（Repos / chezmoi / Clocks / Weather），用 `.slint` 文件描述界面，按 SDD §9 信息架构与颜色语义。
- **T2.10** 刷新策略（SDD §8）：启动自检 + 后台线程采集 + 手动刷新 + 定时刷新；时钟独立每秒刷新。
- **T2.11** 错误/降级展示（缺 git/chezmoi 提示、fetch 失败标记、天气降级、上次刷新时间）。
- **T2.12** `.desktop` 入口与构建说明。
- **验收**：契约测试全过；在 Linux 上读真实配置正确展示四区；后台采集不卡 UI。

## M3 — app-macos（Swift + SwiftUI）

> 完整独立实现；与 app-linux 无代码共享，仅共享 `docs/test-vectors/`。

### M3a 采集层

- **T3.1** Xcode/Swift 工程脚手架与依赖。
- **T3.2** 数据模型（SDD §5 全部类型，Swift 原生 struct/enum）。
- **T3.3** 配置加载（SDD §4，与 Linux 同规格；TOML 解析库或自实现）。
- **T3.4** 子进程封装（`Process`，含超时与错误区分）。
- **T3.5** git 采集与解析（SDD §7.1）+ `RepoState` 派生（§7.2）。
- **T3.6** chezmoi 采集（SDD §7.3）。
- **T3.7** 天气采集（SDD §7.4：`URLSession` + WMO 映射 + 降级）。
- **T3.8** `collect_snapshot` 聚合 + `check_environment`。
- **测试**：**用 XCTest 加载同一份 `docs/test-vectors/` 跑契约测试**；配置/子进程单测；少量 e2e 冒烟。

### M3b UI

- **T3.9** 四分区 SwiftUI 视图，信息架构/颜色语义与 Linux 端一致。
- **T3.10** 刷新策略：启动自检 + 后台队列（`Task`/`DispatchQueue`）采集 + 手动 + 定时；时钟用 `Timer` 独立刷新。
- **T3.11** 错误/降级展示同 Linux。
- **T3.12** 配置读取统一 `~/.config/w_dashboard/config.toml`；`.app` 打包说明。
- **验收**：契约测试全过；在 M2 Mac 上读真实配置正确展示；体验地道原生。

## M4 — 两端一致性核对与打磨

- **T4.1** 一致性核对：两端对同一组真实仓库/配置给出相同的 `state` 结论；两端均通过同一份测试向量。
- **T4.2** 信息架构/颜色语义/降级文案对齐。
- **T4.3** 错误路径走查：无网络、无 git、无 chezmoi、非法 tz、超大仓库列表性能。
- **T4.4** 顶层 README 收尾（安装、配置、两端构建与运行）。
- **验收**：两端结论一致且都过向量；常见异常均有可读降级；文档可让新机器从零跑起来。

## M5 — 刷新体验：仓库增量刷新

> 依据 [ADR-010](architecture/adr-010-incremental-repo-refresh.md) 与 [SDD §8.1](sdd.md)。
> 纯 UI 层调度改动：`collect_repo` / `collectRepo` 及 §7 的解析与派生规则一个字不改，**不新增也不修改任何测试向量**。

- **T5.1** 规格先行：写 ADR-010（为什么从"整批串行"改为"并发 + 增量"）、在 SDD §8 增加 §8.1 增量刷新契约（6 条规则）、§9 颜色语义补上"采集中=灰"。
- **T5.2** app-linux 实现（`src/main.rs`）：
  - channel 消息由 `Vec<RepoStatus>` 改为 `RepoUpdate { token, index, status }`，每采完一个即发送；
  - `spawn_collect_repos` 改为最多 `REPO_WORKERS = 4` 的 worker 线程池（`AtomicUsize` 抢任务）；
  - 新增 `RepoUi`（长期存在的 `VecModel<RepoRow>` + 代际 token + 未完成计数），`begin()` 种行、`apply()` 用 `set_row_data` 只重画一行；
  - 轮询 timer 一个 tick 内 `while try_recv` 消费全部到达的结果；
  - `.slint` 无需改动（徽标文案/颜色由 Rust 侧填入 `RepoRow`）。
- **T5.3** app-macos 实现（`AppState.swift` / `RepoListView.swift`）：
  - `refresh()` 先种 `repoStatuses` 并置 `pendingRepoIndices`，再按 4 并发的 `OperationQueue` 逐个采集；
  - `apply(status:at:token:)` 回主线程写单行、按 token 丢弃过期结果、最后一行落地才清 `refreshing`；
  - 行内 pending 时显示灰色 `Checking…` 徽标。
- **T5.4** 一致性核对：两端对照 SDD §8.1 的 6 条规则逐条走查（并发上限、行序稳定、种子行、采集中徽标、代际 token、收尾语义）。
- **验收**：
  - 点刷新后**第一个**仓库的结果立即出现，不再等全部采完；
  - 多仓库场景总耗时明显下降（开 `fetch_remote` 时约为原来的 1/4）；
  - 一个卡到 `command_timeout_secs` 的仓库只让**自己那一行**停在"采集中"，其余行照常更新；
  - 手动刷新与定时刷新叠加时，旧一轮结果不覆盖新一轮；
  - 刷新期间行序始终等于配置顺序；
  - 两端各自的既有测试仍全过（`cargo test` / `swift test`），测试向量无改动。

## M6 — 仓库同步操作：Pull / Push / Fetch 按钮

> 依据 [ADR-011](architecture/adr-011-explicit-safe-git-actions.md) 与 [SDD §7.5](sdd.md)。
> 从"纯只读"放开到三个**显式的安全同步操作**；`allowed_actions`（状态→按钮显隐）是纯函数、进测试向量，
> 三个操作本身有副作用、走网络，只做 e2e 冒烟。§7.1/§7.2 的采集与派生规则一个字不改。

- **T6.1** 规格先行：写 ADR-011；SDD §6 加 `allowed_actions` / `run_repo_action` / `GitActionResult`，§7 新增 §7.5（命令 + 显隐表 + 执行语义），§8.1 补"操作后定向单行重采"，§9 Repos 补操作按钮，§10.2 加 `repo-actions/` 类别，§12 非目标条目改为精确表述；同步 `AGENTS.md` 核心约束 #4 与 `.cursor/rules/ui-no-logic.mdc`。
- **T6.2** 测试向量：`docs/test-vectors/repo-actions/` 覆盖 §7.5 显隐表 7 个状态（`clean` / `needs-pull` / `needs-push` / `diverged` / `dirty` / `no-upstream` / `error`），格式 `{ "input": "<RepoState>", "expected": { "pull": bool, "push": bool, "fetch": bool } }`。两端契约测试各加一个 `repo-actions` 用例。
- **T6.3** app-linux 实现：
  - `src/git.rs`：`RepoAction` 枚举、`GitActionResult`、纯函数 `allowed_actions(RepoState)`、副作用函数 `run_repo_action(&RepoConfig, RepoAction, Duration)`（`pull --ff-only` / `push` / `fetch --quiet`，复用 `run_git` 封装）。
  - `ui/app-window.slint`：`RepoRow` 加 `can_pull` / `can_push` / `can_fetch` / `action_busy` / `action_note` / `action_ok`；窗口加 `auto_fetch` 属性（Fetch 按钮显隐条件 `can_fetch && !auto_fetch`）；repo 卡片加按钮行 + 结果文本；新增 `callback repo_action(string, string)`。
  - `src/main.rs`：`repo_row_from_status` 填 `can_*`（调 `git::allowed_actions`）；`start_repo_refresh` 每次 `ui.set_auto_fetch(cfg.fetch_remote)`；新增 `mpsc` 通道 `RepoActionUpdate { path, result, status }`；`on_repo_action` 标记该行 busy → 后台线程跑 `run_repo_action` 然后 `collect_repo` → 回主线程按 `path` 定位并回填该行 + 写 `action_note`；操作按钮在 `refreshing` 或该行 `action_busy` 时禁用。
  - `tests/vectors.rs` 加 `repo_actions_vectors`；`tests/` 加一个 e2e 冒烟（临时 bare remote + 克隆，制造 behind/ahead，跑 Pull/Push）。
- **T6.4** app-macos 实现（对齐同一套语义）：
  - `Sources/WDashboardCore/Git.swift`：`RepoAction`、`GitActionResult`、`allowedActions(_:)`、`runRepoAction(repo:action:timeout:)`。
  - `Sources/WDashboardApp/AppState.swift`：`repoAction(path:action:)` — 用 `repoQueue` 跑操作 + 重采，主线程按 `path` 回填行；`Set<String>` 记 busy 行、`[String:GitActionResult]` 记结果。
  - `Sources/WDashboardApp/RepoListView.swift`：按 `allowedActions(repo.state)` 显示按钮（Fetch 额外要求 `!appState.config.fetchRemote`），busy / refreshing 时禁用，行内显示结果。
  - `Tests/WDashboardCoreTests/VectorTests.swift` 加 `testRepoActionsVectors`；加一个 e2e 冒烟。
- **T6.5** 一致性核对：两端对照 §7.5 逐条走查——显隐表 7 行、三个命令、执行语义 7 条（后台执行 / 仅限允许 / 操作后重采该行 / 结果提示与清除时机 / 失败降级 / 与整体刷新的关系 / Fetch 按钮渲染条件）。
- **验收**：
  - `NeedsPull` 仓库点 Pull 后，该行自动变为 `Clean`，行内显示 `Fast-forwarded …`；
  - `NeedsPush` 仓库点 Push 后变为 `Clean`；
  - 默认 `fetch_remote == true` 时不出现 Fetch 按钮（刷新已自动 fetch）；设 `fetch_remote = false` 后，除 `Error` 外每行出现 Fetch 按钮；
  - `Diverged` / `Dirty` / `NoUpstream` 不显示 Pull / Push；`Error` 无任何按钮；
  - `pull --ff-only` 在不能快进时干净失败，工作区与 HEAD 不变，行内显示 stderr 首行；
  - 操作期间该行按钮禁用、显示进行中文案；操作只影响该行，其余行照常；
  - 两端 `repo-actions` 向量全过，既有 `cargo test` / `swift test` 全过，向量除新增 `repo-actions/` 外无改动。

## M7 — 单行手动刷新按钮

> 依据 [ADR-010 后续](architecture/adr-010-incremental-repo-refresh.md) 与 [SDD §8、§8.1](sdd.md)。
> 纯 UI 层：复用 §7.5 已建立的"定向单行采集"通道，不动采集/派生规则，不改测试向量。

- **T7.1** 规格先行：ADR-010 加"后续（单行手动刷新）"一节；SDD §8 拆出"手动刷新（整体/单行）"两条、§8.1 末尾把"操作后重采该行"扩写为通用的"定向单行采集"（两种触发场景 + 共同语义）、§9 Repos 补单行刷新按钮。
- **T7.2** app-linux 实现：
  - `ui/app-window.slint`：`RepoRow` 加 `row_refreshing: bool`；新增 `callback repo_refresh(string)`；repo 卡片按钮行加一个小的**图标按钮**（`ui/icons/refresh.svg`，双箭头循环图标，`colorize` 跟随文字色；任何状态可用，含 `Error`），`row_refreshing` / `action_busy` / `refreshing` 时禁用、刷新中图标半透明。
  - `src/main.rs`：`RepoActionUpdate.result` 改 `Option<GitActionResult>`（`None` = 单行刷新）；`on_repo_refresh` 标记该行 `row_refreshing` → 后台线程 `collect_repo`（传当前 `fetch_remote`）→ 复用 `action_tx` 回填该行、清空 `action_note`；`repo_row_from_status` / `seeded_row` 处理新字段。
- **T7.3** app-macos 实现（对齐同一套语义）：
  - `Sources/WDashboardApp/AppState.swift`：`Set<String> repoRowRefreshingPaths`；`refreshRepoRow(path:)` 用 `repoQueue` 跑 `collectRepo`（传 `config.fetchRemote`），主线程按 `path` 回填、清 `repoActionResults[path]`；整体 `refresh()` 一并清空该集合。
  - `Sources/WDashboardApp/RepoListView.swift`：每行加小的**图标按钮**（SF Symbol `arrow.triangle.2.circlepath`，`.borderless`；刷新中换成 `ProgressView` 转圈），`rowRefreshing` / `busy` / `refreshing` 时禁用；`Error` 行也显示。
- **T7.4** 一致性核对：两端对照 SDD §8.1"定向单行采集"共同语义逐条走查（不分配新 token / 同参数含 fetch / 采集期间该行按钮全禁用 / 清除上一次操作提示 / 不改 `refreshing` 但更新 `last_updated`）。
- **验收**：
  - 任一仓库行点小 Refresh 按钮，只有该行进入"Refreshing…"并在采完后回填，其余行、`refreshing` 状态、天气都不动；
  - 顶部大 Refresh 按钮行为不变（整体刷新）；
  - `Error` 行也能点单行 Refresh；
  - 单行刷新会清掉该行上一次的 Pull/Push/Fetch 结果提示；
  - 整体刷新进行中时该行所有按钮（含单行 Refresh）禁用；
  - 既有 `cargo test` / `swift test` 全过，测试向量无改动。

## M8 — 番茄钟：面板 + 闪烁托盘/菜单栏图标

> 依据 [ADR-012](architecture/adr-012-pomodoro-timer.md) 与 [SDD §11](sdd.md)。
> 移植自作者的网页版 `pomodoro-vue`。纯逻辑（`pomodoro_view` / `pomodoro_reduce`）是纯函数、进测试向量；
> 定时器 / 托盘图标 / 通知 / 声音是各端 UI 层副作用，只做人工走查。不碰 §7 任何采集与派生规则。

- **T8.1** 规格先行：写 ADR-012；SDD §1 概述补第 5 项，§4 加 `[pomodoro]` 段与校验规则，§5.6 加 `PomodoroPhase` / `PomodoroState` / `PomodoroView`，§6 加 `pomodoro_view` / `pomodoro_reduce` 签名，§9 把 Pomodoro 列为置顶分区 + 颜色语义，§10.2 加 `pomodoro/` 与 `pomodoro-transition/` 类别，新增 §11「番茄钟」（分层 / 派生规则 / 迁移规则 / 时长冻结 / UI 职责含配置重载 / 非目标），§13 非目标补一条；同步 `AGENTS.md`「项目是什么」、`config.example.toml`、`.cursor/rules/ui-no-logic.mdc`、`GLOSSARY.md` 术语。
- **T8.2** 测试向量：
  - `docs/test-vectors/pomodoro/`（10 个）：`{ "input": { "phase", "phase_started_at", "focus_secs", "break_secs", "now" }, "expected": { PomodoroView 全字段 } }`。覆盖 SDD §11.2 表每一行 + 临界（`elapsed == duration` 恰好）+ overtime + `Idle`（`phase_started_at: null`）。
  - `docs/test-vectors/pomodoro-transition/`（13 个）：`{ "input": { "state": { PomodoroState }, "event": "<PomodoroEvent>", "now" }, "expected": { PomodoroState } }`。覆盖 SDD §11.3 迁移表每一条 + `Tick` 恰好触发 `FocusEnded` / `BreakEnded` 的临界 + `*Ended` 超时数小时 `Tick` 仍不变（无自动收工，2026-10-13）+ `Tick` 未到时不变。
  - 两端契约测试各加 `pomodoro` / `pomodoro_transition` 用例。
- **T8.3** app-linux 实现（✅ 已完成，除真机烟测）：
  - `src/pomodoro.rs`：`PomodoroPhase` / `PomodoroState` / `PomodoroView` / `PomodoroEvent`；纯函数 `pomodoro_view(&PomodoroState, i64)` 与 `pomodoro_reduce(PomodoroState, PomodoroEvent, i64)`。
  - `src/config.rs`：`PomodoroConfig` + `[pomodoro]` 段解析（`enabled` / `focus_minutes` / `break_minutes` / `notify` / `sound`，默认 25/5/true/true，`<= 0` 报错）。
  - `ui/app-window.slint`：置顶分区卡片（phase 标签 / 剩余 `mm:ss` / 进度条 / 三个按钮）；窗口加 `pomodoro_*` 属性 + `window_title` + `callback pomodoro_event(string)`；`pomodoro_enabled == false` 时整卡隐藏。
  - `src/main.rs`：内存持有 `PomodoroState`；1 秒 `slint::Timer` 跑 `Tick` + 重渲染；进入 `FocusEnded` 边沿触发通知 + 提示音（`notify-send` / `canberra-gtk-play`·`paplay` 子进程），进入 `BreakEnded` 边沿只触发通知（不响），失败静默；`[pomodoro]` 启动时读一次（v1 无热重载）；`window_title` 加 `⏰` 前缀作无托盘兜底。
  - `src/tray.rs`：`ksni`（`cfg(target_os = "linux")` target 依赖，`blocking` feature，纯 Rust/zbus，非 Linux 为 stub）起 StatusNotifierItem，按 phase 换 ARGB32 色块图标（`*Ended` 用独立线程 ~1.5Hz 闪烁），右键菜单项回投 `PomodoroEvent` 走 `mpsc` + 250ms 轮询 `slint::Timer`；无 `StatusNotifierWatcher` 时 `spawn` 返回 `None` → 仅 `⏰` 标题兜底。
  - `tests/vectors.rs` 加 `pomodoro_view_vectors` / `pomodoro_transition_vectors`；`tests/config_pomodoro.rs`（5 例）。
- **T8.4** app-macos 实现（✅ 已完成）：
  - `Sources/WDashboardCore/Pomodoro.swift`：`PomodoroPhase` / `PomodoroState` / `PomodoroView` / `PomodoroEvent`；`pomodoroView(_:now:)` 与 `pomodoroReduce(_:_:now:)`。
  - `Sources/WDashboardCore/Config.swift` + `TOML.swift`：`PomodoroConfig` + `[pomodoro]` 段解析（同规格）。
  - `Sources/WDashboardApp/PomodoroPanelView.swift`：置顶分区 SwiftUI 视图（名为 `PomodoroPanelView`，避开与 core `PomodoroView` 同名）；`AppState.swift` 持有 `PomodoroState` + `Task` 每秒 `Tick`，`@Published pomodoro: PomodoroView` 供渲染；进入 `FocusEnded` 边沿 `osascript display notification` + `NSSound(named:"Glass")`，进入 `BreakEnded` 边沿只通知；`[pomodoro]` 启动时读一次。
  - `Sources/WDashboardApp/AppDelegate.swift`：`StatusItemController` 按 phase 切 `button.image`（`timer` SF Symbol；`*Ended` `paletteColors` 红/橙非模板 + `Timer` ~0.65s 闪烁），进入 `*Ended` `NSApp.requestUserAttention(.criticalRequest)`，离开时 `cancelUserAttentionRequest`；`WDashboardApp.swift` 用 `appState.onPomodoroPhaseChange` 接线。
  - `Tests/WDashboardCoreTests/VectorTests.swift` 加 `testPomodoroViewVectors` / `testPomodoroTransitionVectors`；`ConfigPomodoroTests.swift`（5 例）。
- **T8.5** 一致性核对：两端对照 SDD §11 逐条走查——§11.2 派生表 5 行、§11.3 迁移表 6 条 + 时长冻结、§11.4 UI 职责 7 条（1s tick / 面板 / 托盘状态机 4 态 / 边沿触发：FocusEnded 三样 & BreakEnded 无声 / 确认停止提醒 / 无 SNI 兜底 / 无热重载）。
- **验收**：
  - 点「开始专注」后剩余时间每秒递减，进度条推进；到 0 进入 `FocusEnded`——托盘/菜单栏图标开始红色闪烁、弹一条系统通知、响一次提示音；
  - `FocusEnded` 状态一直闪，直到点「开始休息 / 开始专注 / 停止」之一才停；
  - 「开始休息」倒计时结束进入 `BreakEnded`，图标橙色闪烁、弹通知，但**不响提示音**；
  - `*Ended` 无人点就一直闪，不会自动回 `Idle`（用向量覆盖）；`Idle` 时图标一直闪琥珀色（`idle_nudge = false` 可关）；提醒期间系统照常休眠；
  - `pomodoro.enabled = false` 时面板与托盘状态都不出现（改配置后重启生效，v1 无热重载）；
  - `focus_minutes` / `break_minutes` 改动重启后生效；`pomodoro_reduce` 的时长冻结由向量锁定；
  - `notify = false` 关掉通知、`sound = false` 关掉提示音，闪图标都不受影响；
  - 应用重启后回到 `Idle`（状态不持久化）；
  - Linux 无 SNI host 时改为面板横幅 + 窗口标题 `⏰` 前缀；
  - 两端 `pomodoro` / `pomodoro-transition` 向量全过，既有 `cargo test` / `swift test` 全过，其余向量无改动。

---

## M9 — 顶部「当下（Now）」区：番茄钟 + 时钟合并 / 环形进度

> 依据 [ADR-013](architecture/adr-013-now-panel-merge.md)。把主窗口顶部两张稀疏卡片（Pomodoro、Clocks）
> 合为一张「当下」卡：左半番茄钟（环形进度环 + 按钮），右半时钟。**纯 UI 层调整**——番茄钟纯逻辑、
> `pomodoro_view.progress` 语义、所有测试向量一律不动。

- **T9.1** 规格先行：写 ADR-013；SDD §9 改为"四个视觉分区（当下 / Repos / chezmoi / Weather）、
  信息条目仍 5 项、番茄钟仍逻辑第 1 项"，§11.4 步骤 2 面板描述改为环形进度环 + 「当下」卡左半区、
  强提醒只作用于番茄钟子区域；同步 `GLOSSARY.md`（新增「当下（Now）区」词条）、`docs/architecture/README.md` 索引。
  `pomodoro/` 与 `pomodoro-transition/` 向量、§5.6 / §11.2 的 `progress` 语义**不改**。
- **T9.2** macOS（`app-macos`）：
  - 新增 `Sources/WDashboardApp/NowPanelView.swift`（或在 `ContentView` 内组合）：一张 `.regularMaterial`
    卡，`HStack`——左 `PomodoroPanelView`、右 `ClocksView` 内容；`pomodoro.enabled == false` 时左半不渲染，
    卡片退化为纯时钟。
  - `PomodoroPanelView`：横向 `ProgressView` 换成环形进度环（`Circle().trim(from:0,to:progress)` +
    `.rotationEffect(-90°)`，`mm:ss` / `+mm:ss` 居中 `Text`，环色 = 现有 `accent`）。`*Ended` 高亮边框
    与空闲提醒提示只包住番茄钟子区域（现状即如此，合并后确认不外溢到时钟）。
  - `ContentView`：`ScrollView` 里第一项换成「当下」卡；删掉原先单独的 `ClocksView` 分区调用；
    分区顺序变为 当下 / Repos / chezmoi(隐含) / Weather。
  - `ClocksView`：日期行改为省略或小字（保留 label + 时间为主）。
  - `swift build` + `swift test` 全绿（测试无新增/改动——纯 UI）。
- **T9.3** Linux **Slint 主窗口**：**待跟进**，不在本次交付。跟进前保持"番茄钟单行置顶 + 时钟单独卡"，
  信息顺序不变即可（SDD §9 允许布局各端适配）。KDE plasmoid（`app-linux/plasmoid/`）是面板小组件、
  对应 macOS 菜单栏项而非主窗口，已把"北京时钟 + phase"并在一起——**不需要因本里程碑改动**。
- **验收**：
  - macOS 主窗口顶部是一张卡，左番茄钟（环形进度环，时间居中，环随倒计时推进 / `*Ended` 满环变色）、
    右北京 + 纽约时钟；
  - `pomodoro.enabled = false` 时该卡只剩时钟；
  - `*Ended` 时高亮只在番茄钟半区，时钟不受影响；
  - 番茄钟按钮行为、tick、通知 / 声音 / 托盘图标、空闲提醒全部与 M8 一致；
  - `swift test` 全过，向量零改动；
  - Linux 两端未改，仍按原布局工作。

---

## M10 — 网络健康：`Network`标签页

> 依据 [ADR-014](architecture/adr-014-network-health.md) 与 [SDD §12](sdd.md)。测的是**实际路径**
> （跟随默认路由与系统代理）。纯逻辑（ping 解析 / 采样统计 / 分组汇总 / Captive 判定 / 健康等级 / 吞吐量）进向量；
> 探测、测速、链路信息、触发调度属采集入口与 UI 层。**macOS 先落地，Linux 待跟进。**

- **T10.1** 规格先行（✅）：ADR-014；SDD §1 第 6 项、§4 `[network]` / `[[network_targets]]`、§5.7 模型、§6 接口、§9 顶部标签切换、§10.2 第 9–14 类向量、新增 §12「网络健康」（原 §12–§14 顺延为 §13–§15）、§14 非目标补一条；同步 `GLOSSARY.md`、`config.example.toml`、`AGENTS.md`、`.cursor/rules/ui-no-logic.mdc`、ADR 索引。
- **T10.2** 测试向量（✅）：`ping-output/`（6）、`probe-stats/`（7）、`probe-group/`（5）、`captive-portal/`（4）、`network-health/`（15）、`throughput/`（4）。
- **T10.3** app-macos 实现（✅；真机走查见下方验收，测速未在公共 Wi-Fi 上按按钮实测）：
  - `Sources/WDashboardCore/Network.swift`：模型（`ProbeStats` / `TargetResult` / `GroupSummary` / `NetworkReport` / `SpeedItem` / `SpeedTestReport` / 枚举）+ 纯函数 `parsePing` / `probeStats` / `probeGroupSummary` / `classifyCaptive` / `networkHealth` / `throughputMbps`。
  - `Sources/WDashboardCore/NetworkProbe.swift`：`probeNetwork(config)`——网关（`ipconfig getoption` + `ping` 子进程，复用 `Process.swift` 超时机制）、HTTP RTT（ephemeral `URLSession` + `URLSessionTaskMetrics`）、TCP 握手（`Network.framework` `NWConnection`）、Captive（绑定 Wi-Fi 接口、无代理、不跟随重定向）；`runSpeedtest(config, onStep:)`。
  - `Config.swift` + `TOML.swift`：`[network]` 与 `[[network_targets]]` 解析与校验（§12.2），无目标时用 5 个内置缺省。
  - UI：`ContentView` 顶部分段控件 `[ Dashboard | Network ]`；新增 `NetworkView.swift`（概览 / Wi-Fi / 延迟表 / 测速）；`AppState` 持有最近 `NetworkReport` / `SpeedTestReport`，按 §12.8 调度（启动 / 定时 / `NWPathMonitor` 去抖 3s / 手动，进行中合并，测速期间顺延）。
  - 链路信息：`NWPathMonitor`（可用性 / 接口类型 / VPN）、`CFNetworkCopySystemProxySettings`（系统代理）、CoreWLAN（SSID / RSSI / 噪声 / 速率 / 信道 / 频段）；`Resources/Info.plist` 加 `NSLocationUsageDescription` / `NSLocationWhenInUseUsageDescription`，进入`Network`标签时 `CLLocationManager` 申请授权。
  - `Tests/WDashboardCoreTests/VectorTests.swift` 加 6 类向量；新增 `ConfigNetworkTests.swift`（缺省 / 自定义目标 / 非法 group / 非法 method / 缺字段 / 越界）；新增 `NetworkProbeSmokeTests.swift`（真实联网，仅 `W_DASHBOARD_NET_SMOKE=1` 时运行）。
  - `Scripts/build-app.sh` 末尾 ad-hoc `codesign`，让定位权限绑定到 `.app`。
- **T10.4** app-linux：**待跟进**。网关 `ip route` + `ping`、Wi-Fi `nmcli`、HTTP RTT 用 `reqwest`（读代理环境变量）；Slint 主窗口加标签切换。
- **验收（macOS）**：
  - 主窗口顶部出现 `[ Dashboard | Network ]`；`network.enabled = false` 时不出现；`Dashboard`内容与 M9 一致；
  - 启动后自动完成一轮探测，此后每 60 秒一轮；切换 Wi-Fi 后约 3 秒内自动重测；`Re-check`可手动触发；
  - 延迟表按 网关 / 国内 / 国外 / 家 分组，显示中位延迟 / 抖动 / 丢包；`home.wiloon.com:443` 显示 TCP 握手延迟；
  - 健康等级徽标与 §12.4 一致；在需要网页认证的热点上显示 `Sign-in required`；
  - `Run speed test`依次跑 4 步并显示 Mbps；每方向不超过 8 秒 / 25 MB；测速期间不跑探测；单步失败只影响该格；
  - Wi-Fi 区显示 RSSI / 噪声 / 速率 / 信道 / 频段；授权定位后显示 SSID；
  - 开着 WireGuard / Clash 时，路径行显示 `via VPN` / `system proxy on`，测量结果反映经隧道/代理后的路径；
  - 结果不写盘，重启后为空；
  - 6 类新向量全过，既有 `swift test` 全过。

---

## M11 — app-windows（C# + .NET 10 + WinUI）

> 依据 [ADR-015](architecture/adr-015-windows-winui.md)。完整独立实现；与另两端无代码共享，仅共享 `docs/test-vectors/` 与规格。
> **范围 = macOS 当前功能**：「当下」卡片（番茄钟 + 时钟）、Repos（含 `Manage…` 增删改、Pull / Push / Fetch、单行刷新）、Weather、
> `Network`标签页、常驻托盘图标。chezmoi 面板与另两端一样暂缓。

- **T11.1** 规格先行（✅）：写 ADR-015；ADR-002 加"后续：扩为三端"；SDD §2/§3 加 `app-windows`、§4 Windows 配置路径与路径比较规则、新增 §4.1 仓库增删改与配置写回（回填 macOS / Linux 已有行为）、§5.8 C# 类型示意、§6 加 `add_repo` / `remove_repo` / `update_repo`、新增 §9.1 常驻图标与主窗口生命周期、§9.2 安装与开机自启（回填 macOS 已有行为）、§10.2 注明 `ping-output/` 不适用于 Windows、§11.4 Windows 托盘 / 任务栏闪烁 / 通知 / 提示音（并把通知文案改为与实现一致的英文）、§12.3 Windows 网关采样与 C# 取整写法、§12.5 / §12.7 / §12.8 Windows 机制、§13 构建与分发；全仓库"两端"改为"各端"（`AGENTS.md`、SDD、`GLOSSARY.md`、`.cursor/rules/`、ADR 索引）；`config.example.toml` 补 Windows 路径说明。**测试向量零改动。**
- **T11.2** 开发环境与脚手架（✅；第三方依赖随用到它的任务再加，`windows:install` / `windows:uninstall` 随 T11.6 的安装脚本一起加）：
  - 安装 .NET 10 SDK 与 WinUI 开发组件（Visual Studio 的"WinUI 应用程序开发"工作负载，或命令行安装 Windows App SDK 项目模板）。
  - 建 `app-windows/WDashboard.sln`：`src/WDashboard.Core`（`net10.0`）、`src/WDashboard.App`（WinUI，`net10.0-windows`，不打包：`WindowsPackageType=None`）、`tests/WDashboard.Core.Tests`（xUnit）。依赖：`Tomlyn`、`CommunityToolkit.Mvvm`、`H.NotifyIcon.WinUI`。
  - `.gitignore` 忽略 `bin/` / `obj/` / 发布目录；`Taskfile.yml` 的 `run` 按操作系统分派到对应端（本地开发唯一的启动方式），另加 `windows:build` / `windows:test` / `windows:install` / `windows:uninstall`。
- **T11.3** 采集层（`WDashboard.Core`）（✅）：
  - 数据模型（SDD §5，C# record / enum）。
  - 配置加载（SDD §4：Windows 路径、`~` / `%VAR%` / `$VAR` 展开、UTF-8 与 CRLF / BOM 兼容、默认值、`[pomodoro]` / `[network]` / `[[network_targets]]` 校验与可读错误）；仓库增删改的文本级编辑（SDD §4.1）。
  - 子进程封装：`CreateNoWindow`、UTF-8 解码、超时后杀整个进程树、区分"命令不存在"与"非零退出"、`GIT_TERMINAL_PROMPT=0`。
  - git 采集与解析（§7.1）、`RepoState` 派生（§7.2）、`allowed_actions` / `run_repo_action`（§7.5）。
  - 天气（§7.4：geocoding + forecast + WMO 映射 + 降级）。
  - 番茄钟纯函数 `pomodoro_view` / `pomodoro_reduce`（§11.2 / §11.3）。（✅ 随 T11.2 先行）
  - 网络健康纯函数 `probe_stats` / `probe_group_summary` / `classify_captive` / `network_health` / `throughput_mbps`（不实现 `parse_ping`）；取整用 `MidpointRounding.AwayFromZero`（§12.3）。（✅ 随 T11.2 先行）
  - 采集入口 `probe_network`（网关用 `Ping` API、HTTP RTT、TCP 握手、Captive 绑定物理网卡）与 `run_speedtest`（§12.3–§12.6）。
  - **测试**：xUnit 数据驱动加载 `docs/test-vectors/`，跑除 `ping-output/` 外全部类别；配置单测对齐 macOS 的 `ConfigPomodoroTests` / `ConfigNetworkTests` / `ConfigRepoCrudTests`（含 CRLF 文件与 Windows 反斜杠路径的增删改用例）；e2e 冒烟：临时 git 仓库 + bare remote 跑 Pull / Push；联网冒烟仅在 `W_DASHBOARD_NET_SMOKE=1` 时运行。
- **T11.4** 主窗口 UI（`WDashboard.App`，MVVM）（✅；git 缺失提示文案为 `git not found in PATH — repo status unavailable`，Wi-Fi 噪声 / SNR 按 §12.7 固定显示 `—`）：
  - 顶部 `[ Dashboard | Network ]`（`network.enabled == false` 时隐藏）；`Dashboard` = 「当下」卡（环形进度环 + 主切换按钮 + `Stop` | 时钟）/ Repos / Weather（§9）。
  - Repos：`Manage…` 对话框（§4.1）、整体 `Refresh`、状态徽标颜色、Pull / Push / Fetch 按钮与行内结果、单行刷新图标按钮（§7.5、§8、§8.1：并发 4、行序稳定、种子行、`Checking…` 徽标、代际 token、收尾语义）。
  - 刷新策略（§8）：启动 `check_environment` + 后台采集 + 手动 + 定时；时钟每秒刷新；git 缺失与天气失败的降级展示。
  - `Network`页（§12.8）：概览 / Wi-Fi / 延迟表 / 测速；触发调度（启动 / 定时 / 网络切换去抖 3 秒 / `Re-check`，进行中合并，测速期间顺延）；链路信息（§12.7 Windows 机制，含 `Open location settings` 链接）。
  - 所有采集在后台 `Task` 执行，结果经 `DispatcherQueue` 回 UI 线程。
- **T11.5** 常驻图标与生命周期（§9.1、§11.4）：
  - 托盘图标（预制 `.ico`）+ 两行 tooltip（北京时间 + 番茄钟状态）+ 右键菜单 `Start focus` / `Start break` / `Stop` / `Exit`；左键唤起主窗口。
  - 1 秒 tick、`*Ended` 边沿触发通知（`AppNotificationManager`）与提示音（仅 `FocusEnded`）、红 / 橙闪烁 + `FlashWindowEx`、确认后复位；空闲提醒琥珀闪烁（不闪任务栏）。
  - 关闭按钮 = 隐藏到托盘；`Exit` 退出；单实例（`AppInstance.FindOrRegisterForKey`，二次启动激活已有窗口）。
- **T11.6** 安装与开机自启（§9.2）：`Scripts/install-windows.ps1`（结束旧进程 → `dotnet publish` 自包含 → 复制到 `%LOCALAPPDATA%\Programs\WDashboard\` → 开始菜单快捷方式 → `HKCU\…\Run` 自启项）与 `Scripts/uninstall-windows.ps1`（不删配置文件）；`app-windows/README.md` 写明构建 / 运行 / 测试 / 安装。
- **T11.7** 一致性核对：与 macOS 用同一份配置、同一组真实仓库对照走查——`RepoState` 结论、按钮显隐、增量刷新 6 条规则、番茄钟 §11.2 / §11.3 / §11.4、健康等级与延迟表、UI 文案与颜色语义。
- **验收**：
  - `dotnet test` 全过：除 `ping-output/` 外的全部测试向量、配置与增删改单测、git 冒烟；
  - 读 `%USERPROFILE%\.config\w_dashboard\config.toml`，与 macOS 用同一份配置时各仓库 `state` 结论一致；git 子进程不闪控制台窗口；
  - `Manage…` 增删改后配置文件其余内容与注释逐字不变，列表随即整体刷新；
  - 「当下」卡、Repos（含按钮与单行刷新）、Weather 的行为与 macOS 一致；后台采集不卡 UI；
  - 番茄钟：时段结束托盘红 / 橙闪烁、任务栏按钮闪烁（窗口未隐藏时）、通知、仅专注结束响提示音；点按钮确认后全部停止；空闲提醒只闪琥珀托盘图标；tooltip 显示北京时间与剩余时间；
  - 关闭窗口后进程仍在、番茄钟继续计时；托盘 `Exit` 退出；重复启动只激活已有窗口；
  - `Network`页：自动探测、切换 Wi-Fi 后约 3 秒重测、健康等级与 §12.4 一致、Captive 在全局 VPN 下仍能判定（WireGuard 开 kill-switch 时为 `Unknown`，见 SDD §12.5）、手动测速 4 步；未授权定位时 SSID 显示 `(needs Location permission)`；
  - 安装脚本执行后开始菜单可搜到 `WDashboard`，注销重新登录后自动启动；卸载脚本清理干净且保留配置。

---

## M12 — 番茄钟提醒加强：再提醒 + 休息结束响铃 + macOS 胶囊式提醒

> 依据 ADR-012「修订 2026-11-30」与 SDD §11.4 步骤 3 / 4 / 5 / 9。**全部是 UI 层**——
> `pomodoro_view` / `pomodoro_reduce` 与 `pomodoro/`、`pomodoro-transition/` 向量一律不动。

- **T12.1** 规格先行：ADR-012 修订节；SDD §4 加 `remind_every_minutes`（缺省 5，`< 0` 报错）、§9.1 macOS 行、§11.4 步骤 3（胶囊 / 节奏 / 减弱动态效果 / Dock 角标）、步骤 4（休息结束也响）、步骤 5（清角标、复位轮次）、新增步骤 9（再提醒）、§11.5；`config.example.toml`、`GLOSSARY.md`「再提醒」词条。
- **T12.2** app-macos（✅ 本次交付）：
  - `WDashboardCore/Config.swift`：`PomodoroConfig.remindEveryMinutes`（缺省 5，负数报错）+ `ConfigPomodoroTests`。
  - `AppState.swift`：进入 `*Ended` 时通知 + 提示音（两种结束都响）；按步骤 9 计算轮次，到点再发通知 / 响声，并回调 App 层重新跳 Dock。
  - `AppDelegate.swift`：`*Ended` 胶囊式亮帧（`bell.fill` + 时间，白字半粗体，红 / 橙底）与同尺寸 template 暗帧；亮 0.9 s / 暗 0.4 s；「减弱动态效果」时常亮；Dock 角标 `+M`，确认清除；再提醒时重新 `requestUserAttention`。
- **T12.3** app-linux：**待跟进**——`remind_every_minutes` 解析、再提醒（`notify-send` + 提示音）、`BreakEnded` 响铃。
- **T12.4** app-windows：**待跟进**——同 T12.3，再提醒另加 `FlashWindowEx`。
- **验收**（macOS）：
  - 休息结束：菜单栏橙色胶囊闪烁、弹通知、**响提示音**、Dock 跳动并显示 `+0` 角标，随超时递增；
  - 不确认时每 5 分钟再来一轮：新通知（正文带超时分钟数）+ 提示音 + Dock 重新跳；点开应用后 Dock 停跳但角标和菜单栏胶囊仍在；
  - 点 `Start focus` / `Stop` 后胶囊、Dock 跳动、角标全部消失；
  - `remind_every_minutes = 0` 关闭再提醒；`sound = false` 时首次与再提醒都不响；
  - 闪烁时菜单栏其他项不左右跳动；开「减弱动态效果」后胶囊常亮不闪；
  - `swift test` 全过，番茄钟向量零改动。

---

## M13 — Dashboard 打磨：天气 / 主时钟 / 番茄钟主按钮

> 依据 SDD §5.4、§7.4（步骤 2、5、6，§7.4.1）、§8「天气失败重试」、§9 第 1、4 项、§10.2 第 6a 项。

- **T13.1** 规格先行：上述 SDD 各节；`docs/test-vectors/wind/`（`beaufort.json` / `compass.json`）；`weather-json/` 新增 `wind-and-today.json`、`today-dropped.json`、`no-current-time.json`，并给已有用例补 `expected_split`。已有向量的 `expected` 只**增加**字段，Linux / Windows 的现有测试不受影响。
- **T13.2** app-macos（✅ 本次交付）：
  - `Weather.swift`：请求内重试（1s / 3s，超时不重试）、geocoding 缓存、新的 `current` 字段与 `forecast_days + 1`；`windBeaufort` / `windCompass` / `splitDays` 纯函数 + 向量测试。
  - `AppState.swift`：天气失败按 60s 起的退避重试（封顶 `refresh_interval_secs`），网络路径变化且当前有错误时立即重采。
  - `WeatherView.swift`：左侧今日概况、右侧未来 N 天、出错降级文案。
  - `ClocksView.swift`：第一项时钟放大；`PomodoroPanelView.swift`：主按钮 `controlSize(.large)`，最小宽 120pt。
- **T13.3** app-linux：**待跟进**。
- **T13.4** app-windows：**待跟进**。
- **验收**（macOS）：`swift test` 跑通 `wind/` 与 `weather-json/`（含 `expected_split`）；断网或切换 VPN 后天气在 1 分钟内自行恢复，期间只显示 `Updated HH:mm · retrying`；右侧不含今天且满 `forecast_days` 天。

## M14 — Dashboard 改版：Repos 标签页 / 番茄钟 / 主时钟农历 / 天气分区

> 依据 ADR-016、ADR-006 修订、SDD §5.5、§9（标签、第 1、4 项）、§9.3、§10.2 第 6b 项；AGENTS.md 约束 8 的农历例外。

- **T14.1** 规格先行：上述文档；`docs/test-vectors/lunar/dates.json`；`config.example.toml` 的 `lunar`。
- **T14.2** app-macos（✅ 本次交付）：
  - `WDashboardCore`：`ClockConfig.lunar`（缺省时钟 `Beijing` 为 `true`）；`lunarLabel` / `lunarDateLabel`；`repoNeedsAttention`；对应测试。
  - `ContentView`：去掉大标题，标签 `Dashboard | Network | Repos (n)`；`Repos` 页放仓库列表。
  - `PomodoroPanelView`：120pt 环，环内 phase + 时间；44pt 高胶囊主按钮（阶段色 + 图标），`Stop` 为下方小号文字按钮。
  - `ClocksView`：主时钟完整日期 + 农历；副时钟仅在日期不同时显示日差。
  - `WeatherView`：`TODAY` / `NEXT N DAYS` 两区，逐日行 + 温度区间条，温度 1 位小数、单位只出现在当前温度。
- **T14.3** app-linux：**待跟进**（农历需选定历表库并跑通 `lunar/` 向量）。
- **T14.4** app-windows：**待跟进**（`ChineseLunisolarCalendar` + `lunar/` 向量）。
- **验收**（macOS）：`swift test` 跑通 `lunar/`；Dashboard 只剩 Now + Weather；有 Needs Pull 的仓库时标签显示 `Repos (n)`。

### M14 第二轮打磨（2026-12-04，macOS）

- 区间条颜色按绝对温度的固定色标；预报行图标固定高度；窗口默认高度贴合内容。
- Idle 环内预告专注时长；`Idle` 隐藏 `Stop`（保留占位）；副时钟竖排一列。
- 天气卡去掉 `Weather` 标题、左区标题 `TODAY · <地点>`；常驻 `Updated HH:mm`。
- 降水图标按 `precip_kind`（雨滴 / 雪花），`< 20%` 用灰色；新增 `docs/test-vectors/precip-kind/`。
- Linux / Windows：**待跟进**。

## M15 — 显示时区 + 第三轮 UI 打磨

> 依据 ADR-017、SDD §4、§9（第 1、4 项、§9.1）、§9.4、§10.2 第 6d 项；AGENTS.md 约束 9。

- **T15.1** 规格先行：上述文档；`docs/test-vectors/display-time/`；`config.example.toml` 的 `display_timezone`；GLOSSARY「显示时区」「主时钟 / 副时钟」。
- **T15.2** app-macos（✅ 本次交付）：`Config.displayTimezone`（缺省 `Asia/Shanghai`，非法报错）；`selectPrimaryClock` / `relativeAge` + 向量测试；主时钟、菜单栏、仓库 `Last updated` / `last fetch`、网络页时间、天气 `Updated` hover 全部按显示时区；第三轮 UI 打磨。
- **T15.2b** 最终打磨（macOS ✅）：圆环描边向内画对齐 16pt 边距；`Updated` 改次要色；降水 `>= 20%` 文字用正文色加粗、不用蓝色；主按钮快捷键 `⌘↩`。
- **T15.3** app-linux / app-windows：**待跟进**。
- **验收**（macOS）：系统时区设为洛杉矶时，除副时钟外界面上所有时间仍为北京时间；`swift test` 跑通 `display-time/`。

## 验收基线（贯穿所有里程碑）

- **测试向量是一致性的权威闸门**：各端的解析与派生（git porcelain、RepoState、chezmoi status、weather JSON、WMO 映射）都必须通过 `docs/test-vectors/` 中的同一份用例（Windows 不跑 `ping-output/`，见 SDD §10.2）。
- 任何影响行为的变更：**先改 SDD 与测试向量，再让各端各自同步实现**（见 ADR-008）。
- 任何单项数据源失败都不得导致整体崩溃或空白。
- 所有联网与子进程调用均有超时与降级。
- 各端在相同配置下对同一仓库/配置给出一致的状态结论。

## 当前阶段不做（与 SDD §14 一致）

后端/服务端、跨机汇总、Web 端、历史/告警、多用户/鉴权、共享二进制 core / FFI。
git 写操作只做 `pull --ff-only` / `push` / `fetch` 三个显式安全操作（M6、ADR-011）；不做 commit / merge / rebase / 冲突解决 / stash 等。
番茄钟只做久坐提醒（M8、ADR-012）；不做长休息 / 统计 / 跨重启恢复 / 任务清单 / 多计时器。
网络健康只看"此刻"（M10、ADR-014）；不存历史 / 不告警 / 不自动测速 / v1 不测到家速率。
