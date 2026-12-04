# w_dashboard 软件设计文档（SDD）

> 本文档描述 w_dashboard 的系统设计。架构决策的理由见 [docs/architecture](architecture/)。
> 本文档定义"做成什么样"，task spec 定义"按什么顺序做"。
>
> **本文档是单一事实来源（见 ADR-008）。** Linux、macOS、Windows 各端独立用各自原生技术实现（见 ADR-002、ADR-015），
> 都必须忠实于本文档的数据模型、逻辑接口、派生规则，并通过同一份测试向量（§10）。

## 1. 概述

w_dashboard 是一个**纯本地原生桌面应用**，在每台主机上独立运行。它展示**本机**的：

1. **Git 仓库同步状态**——配置中关注的仓库是否有未提交改动、未 push 提交、需要 pull 的远程更新、或已分叉。
2. **chezmoi 配置同步状态**——本地 home 是否有未应用/未提交的配置，远程是否有需要拉回的配置。
3. **多时区时间**——北京、纽约及任意可配置时区的当前时间。
4. **天气**——当前与未来数日预报（数据源 Open-Meteo）。

并内置一个**常驻桌面小工具**：

5. **番茄钟**——专注 / 休息计时；时段结束时闪烁托盘/菜单栏图标做强提醒（见 §11、ADR-012）。

以及一个独立的`Network`标签页：

6. **网络健康**——本机所连网络的延迟 / 丢包 / 抖动、Captive Portal、Wi-Fi 链路信息与手动测速（见 §12、ADR-014；macOS 先落地）。

无后端、无数据库、无网络服务（仅天气、网络探测 / 测速直接调用公网端点）；番茄钟状态与网络检测结果只存内存，不跨重启保留。

## 2. 架构总览

不存在共享的二进制/库。各端是**三套完整、独立的原生实现**，由同一份规格驱动、由同一份测试向量约束一致。

```
                         ┌───────────────────────────────────────────┐
                         │                 规格（SSOT）               │
                         │   ADR + SDD（数据模型/接口/派生规则）       │
                         │   + docs/test-vectors/（行为契约）          │
                         └──────┬──────────────┬──────────────┬──────┘
                                │   AI 依据规格各自生成         │
                ┌───────────────▼───┐  ┌───────▼───────────┐  ┌▼──────────────────┐
                │    app-linux      │  │    app-macos      │  │    app-windows    │
                │   Rust + Slint    │  │  Swift + SwiftUI  │  │ C# + .NET + WinUI │
                │ ┌───────────────┐ │  │ ┌───────────────┐ │  │ ┌───────────────┐ │
                │ │ config/git/   │ │  │ │ config/git/   │ │  │ │ config/git/   │ │
                │ │ chezmoi/      │ │  │ │ chezmoi/      │ │  │ │ chezmoi/      │ │
                │ │ weather/model │ │  │ │ weather/model │ │  │ │ weather/model │ │
                │ ├───────────────┤ │  │ ├───────────────┤ │  │ ├───────────────┤ │
                │ │   UI 层       │ │  │ │   UI 层       │ │  │ │   UI 层       │ │
                │ └───────────────┘ │  │ └───────────────┘ │  │ └───────────────┘ │
                └─────────┬─────────┘  └─────────┬─────────┘  └─────────┬─────────┘
                          └──── 子进程 / HTTP：git / chezmoi / Open-Meteo ────┘
```

- 每端内部都建议分为**采集层**（config/git/chezmoi/weather/model）与 **UI 层**，两层解耦。番茄钟的纯逻辑（§11）同属核心层——不联网、不调命令，只是确定性状态机。
- 各端各自用最地道的原生类型与库，不为跨语言一致而妥协（无 FFI、无跨语言构建链）。
- 一致性由 §7 的精确派生规则 + §11 的番茄钟规则 + §12 的网络健康规则 + §10 的共享测试向量保证。

## 3. 仓库目录结构

```
w_dashboard/
├── docs/
│   ├── architecture/        # ADR
│   ├── sdd.md               # 本文档
│   ├── task-spec.md         # 实现任务拆解
│   └── test-vectors/        # 语言无关行为契约（JSON），各端测试共享，见 §10
│       ├── git-porcelain/   # porcelain 文本 → RepoStatus
│       ├── repo-state/      # 字段组合 → RepoState
│       ├── chezmoi-status/  # chezmoi status 文本 → ChezmoiEntry[]
│       └── weather-json/    # Open-Meteo JSON → WeatherReport
├── app-linux/               # Rust + Slint：完整独立实现
├── app-macos/               # Swift + SwiftUI：完整独立实现
├── app-windows/             # C# + .NET 10 + WinUI：完整独立实现（ADR-015）
└── config.example.toml      # 配置模板（各端共用同一格式）
```

各端内部模块划分由各端按语言习惯决定（如 Rust 的 mod、Swift 的文件/类型、C# 的项目/命名空间），但都应体现"采集层 / UI 层"的分层。

## 4. 配置 schema

路径：`$XDG_CONFIG_HOME/w_dashboard/config.toml`，回退 `~/.config/w_dashboard/config.toml`（各端一致，macOS 也用 `~/.config/`，见 ADR-004）。
Windows 同一规则（ADR-015）：设置了 `XDG_CONFIG_HOME` 环境变量时用 `%XDG_CONFIG_HOME%\w_dashboard\config.toml`，否则 `%USERPROFILE%\.config\w_dashboard\config.toml`；不使用 `%APPDATA%`（便于 chezmoi 跨机统一管理）。

```toml
[general]
# 后台自动刷新间隔（秒）。0 表示仅手动刷新。
refresh_interval_secs = 900
# 单个子进程调用超时（秒）
command_timeout_secs = 20
# 是否在刷新时执行 git fetch / chezmoi fetch（联网）
fetch_remote = true
# 显示时区（IANA tz id，缺省 Asia/Shanghai）：主时钟、菜单栏时间、以及应用里所有其他时刻都按它显示；
# 时钟模块的副时钟各按自己的 tz，不受它影响（§9.4、ADR-017）
display_timezone = "Asia/Shanghai"

# 关注的 git 仓库（显式声明绝对路径）
[[repos]]
path = "~/workspace/projects/foo"
# 可选：覆盖显示名，缺省取目录名
name = "foo"

[[repos]]
path = "~/dotfiles-extra"

[chezmoi]
enabled = true
# 可选：显式指定 chezmoi 源目录；缺省由 `chezmoi source-path` 自动探测
# source_path = "~/.local/share/chezmoi"

[[clocks]]
label = "北京"
tz = "Asia/Shanghai"
# 可选：在主时钟（第一项）日期下显示中文农历
lunar = true

[[clocks]]
label = "纽约"
tz = "America/New_York"

[weather]
# 二选一：直接给经纬度，或给地点名（由应用通过 geocoding 解析）
location = "Beijing"
# latitude = 39.9042
# longitude = 116.4074
# 温度单位: "celsius" | "fahrenheit"
temperature_unit = "celsius"
# 预报天数：右侧"未来 N 天"显示的天数，不含今天（请求时向 API 要 forecast_days + 1 天，见 §7.4）
forecast_days = 5

[pomodoro]
# 是否启用番茄钟面板与托盘图标状态；false 时面板隐藏、托盘只保留"点击唤起窗口"行为
enabled = true
# 专注时长（分钟）
focus_minutes = 25
# 休息时长（分钟）
break_minutes = 5
# 时段结束时发一条系统通知（每轮再提醒也发，见 remind_every_minutes）
notify = true
# 时段结束（专注或休息）时播放提示音，每轮再提醒也响；false = 一律不响
sound = true
# 再提醒：*Ended 等待确认期间，每超时满 N 分钟再提醒一轮（通知 + 提示音 + macOS Dock 跳动）；
# 0 = 不再提醒（图标照常一直闪）
remind_every_minutes = 5
# 空闲提醒：只要停在 Idle（没有在专注 / 休息计时），就一直闪托盘/菜单栏图标（琥珀色），
# 提醒开下一个番茄钟。false = Idle 时图标保持静默。
idle_nudge = true

[network]
# 是否启用`Network`标签页与探测；false 时不显示标签、不跑任何探测（见 §12）
enabled = true
# 轻量探测（延迟/丢包/抖动）自动间隔（秒）。0 = 只在启动、网络切换、手动时探测
probe_interval_secs = 60
# 每个目标每轮采样次数（1–50）
probe_samples = 10
# 单次采样超时（毫秒，100–10000）
probe_timeout_ms = 2000
# 手动测速：每个方向的时间上限（秒）与流量上限（MB，10^6 字节），先到先停
speedtest_max_secs = 8
speedtest_max_mb = 25
speedtest_domestic_download_url = "https://mensura.cdn-apple.com/api/v1/gm/large"
speedtest_domestic_upload_url = "https://mensura.cdn-apple.com/api/v1/gm/slurp"
speedtest_overseas_download_url = "https://speed.cloudflare.com/__down?bytes=25000000"
speedtest_overseas_upload_url = "https://speed.cloudflare.com/__up"

# 探测目标。一个都不写时用下面这 5 个内置缺省；写了任意一个则完全以配置为准。
# group: "domestic" | "overseas" | "home"；method: "http"（缺省，需 url）| "tcp"（需 host + port）
[[network_targets]]
label = "AliDNS"
group = "domestic"
url = "https://223.5.5.5/"

[[network_targets]]
label = "Baidu"
group = "domestic"
url = "https://www.baidu.com/favicon.ico"

[[network_targets]]
label = "Cloudflare"
group = "overseas"
url = "https://1.1.1.1/cdn-cgi/trace"

[[network_targets]]
label = "GitHub"
group = "overseas"
url = "https://github.com/robots.txt"

[[network_targets]]
label = "Home"
group = "home"
method = "tcp"
host = "home.wiloon.com"
port = 443
```

配置加载规则（各端按同一规格实现）：
- 文件不存在时返回内置默认配置（空 repos、默认时钟北京/纽约、weather 未配置则天气面板显示"未配置"、pomodoro `enabled=true`、25/5、`notify`/`sound`/`idle_nudge` 均 `true`、`remind_every_minutes = 5`）。
- 字段缺失走默认值；非法值（如非法 tz id、缺少 location 与经纬度、`focus_minutes`/`break_minutes <= 0`、`remind_every_minutes < 0`、`[network]` / `[[network_targets]]` 越界或缺字段，见 §12.2）返回带字段定位的明确错误，UI 展示为可读提示。
- `~` 与环境变量需统一展开。`~` = 当前用户 home（Windows 为 `%USERPROFILE%`）；环境变量支持 `$VAR` / `${VAR}`，Windows 另支持 `%VAR%`。
- 配置文件按 UTF-8 读取，兼容 LF 与 CRLF 换行、兼容带 BOM 的文件。
- **仓库路径的比较**（去重、§4.1 按路径定位、§8.1 种子行按 `path` 匹配）：先展开 `~` / 环境变量再比较字符串。Linux / macOS 按展开后的字符串精确比较；Windows 额外规范化（`/` 统一为 `\`、去掉尾部分隔符）并**不区分大小写**（NTFS 路径默认不区分大小写）。

### 4.1 仓库增删改与配置写回（UI 入口：`Manage repos`）

关注的仓库除手工编辑配置文件外，还可点主窗口 Repos 分区标题行的 `Manage…` 按钮，在 `Manage repos` 对话框里增删改（macOS / Linux 已实现，此处回填为规格）。
这是本应用**唯一写配置文件**的地方，只动 `[[repos]]` 块。

**对话框**（文案英文）：
- 标题 `Manage repos`；列出当前配置里的全部仓库（显示名 + 原始 `path`），每行 `Edit` / `Remove`。
- 表单两个输入框：`Path (e.g. ~/workspace/projects/foo)`、`Display name (optional)`；按钮 `Add`（编辑态为 `Save` / `Cancel`）、`Done`（关闭）。
- 输入去首尾空白；`path` 为空 → 表单下方红字 `Path cannot be empty`，不写文件；写文件失败 → 红字显示错误信息。
- 新增 / 修改 / 删除成功后：重新加载配置，并触发一次**整体**仓库刷新（§8.1）。

**写回语义**（文本级编辑，**不**经 TOML 库重新序列化；保证文件其余行——其他段、注释、空行、键顺序——逐字不变）：

| 操作 | 规则 |
|------|------|
| `add(path, name?)` | 文件不存在则创建（含父目录）。原文非空且不以换行结尾时先补一个换行，再在**文件末尾**追加 `[[repos]]` / `path = "<path>"` / `name = "<name>"`（`name` 为空则省略该行）。`path` 原样写入用户输入（不展开 `~`） |
| `remove(target)` | 找到**第一个**展开后路径与 `target` 匹配（按本节上方的路径比较规则）的 `[[repos]]` 块，删除该块从表头行到下一个表头行（或文件末尾）之前的所有行；找不到则文件不变 |
| `update(target, path, name?)` | 同 `remove` 定位；把该块整体替换为新的 `[[repos]]` / `path` / `name` 三行（`name` 为空则省略）；块内原有的其他键与注释随之丢弃；找不到则文件不变 |

- "块"的识别：去掉行尾注释、去首尾空白后恰为 `[[repos]]` 的行是块头；之后直到下一个以 `[` 开头的行为止都属于该块（含空行与注释行）。
- 字符串写入时转义 `\` 与 `"`（TOML 基本字符串）。Windows 路径里的 `\` 因此写成 `\\`。
- 写文件用原子替换（先写临时文件再替换）。Windows 端还须保留原文件的换行风格（原文含 CRLF 则新增行也用 CRLF），避免混合换行。
- 不做：重复路径检查（重复项照常显示为两行）、`path` 是否存在的校验（不存在的路径会在刷新后显示为 `Error` 行）。

## 5. 逻辑数据模型（语言无关）

下列类型是**逻辑模型**，各端各自用原生类型表达（Rust struct/enum、Swift struct/enum、C# record/enum），字段名可按各语言命名习惯调整，但**语义、可空性、枚举取值必须一致**。

> 时间表示：在**测试向量与跨端约定**中统一用 Unix 秒（整数）；各端内部/展示可转换为原生类型（Swift `Date`、Rust `SystemTime`/`chrono`）并本地化。

### 5.1 DashboardSnapshot（一次刷新的全部数据）

| 字段 | 类型 | 说明 |
|------|------|------|
| `generated_at` | int(unix 秒) | 本次快照生成时间 |
| `repos` | `RepoStatus[]` | 各仓库状态 |
| `chezmoi` | `ChezmoiStatus?` | 未启用则空 |
| `weather` | `WeatherReport?` | 未配置/失败则空 |
| `weather_error` | `string?` | 天气失败信息 |
| `clocks` | `ClockConfig[]` | 透传配置，UI 负责渲染时间 |

### 5.2 RepoStatus

| 字段 | 类型 | 说明 |
|------|------|------|
| `name` | string | 显示名 |
| `path` | string | 仓库路径 |
| `branch` | `string?` | 当前分支；detached 时空 |
| `upstream` | `string?` | 远程跟踪分支；无则空 |
| `ahead` | int | 本地领先（未 push）提交数 |
| `behind` | int | 远程领先（需 pull）提交数 |
| `staged` | int | 暂存改动数 |
| `modified` | int | 已跟踪文件被修改/删除数 |
| `untracked` | int | 未跟踪文件数 |
| `conflicted` | int | 冲突文件数 |
| `state` | `RepoState` | 派生的汇总状态，见 §7.2 |
| `last_fetch_at` | `int?` | 上次成功 fetch 时间 |
| `error` | `string?` | 该仓库采集错误 |

`RepoState` 枚举取值：`Clean` / `Dirty` / `NeedsPush` / `NeedsPull` / `Diverged` / `NoUpstream` / `Error`。

### 5.3 ChezmoiStatus / ChezmoiEntry

| ChezmoiStatus 字段 | 类型 | 说明 |
|------|------|------|
| `source_path` | string | chezmoi 源目录 |
| `pending_changes` | `ChezmoiEntry[]` | home 与源状态存在差异的文件 |
| `source_repo` | `RepoStatus` | 源目录作为 git 仓库的同步状态（复用 §7 逻辑） |
| `error` | `string?` | 采集错误 |

| ChezmoiEntry 字段 | 类型 | 说明 |
|------|------|------|
| `path` | string | 文件路径 |
| `status` | string | chezmoi status 状态码原样透传（如 `M`/`A`/`D`） |

### 5.4 WeatherReport / WeatherNow / WeatherDay

| WeatherReport 字段 | 类型 | 说明 |
|------|------|------|
| `location_label` | string | 地点显示名 |
| `latitude` / `longitude` | float | 经纬度 |
| `fetched_at` | int(unix 秒) | 拉取时间 |
| `current` | `WeatherNow` | 当前天气 |
| `daily` | `WeatherDay[]` | 逐日预报 |
| `temperature_unit` | string | `celsius`/`fahrenheit` |

| WeatherNow 字段 | 类型 | 说明 |
|------|------|------|
| `temperature` | float | 当前温度 |
| `weather_code` | int | WMO code |
| `description` | string | 由 code 映射的文案 |
| `date` | `string?` | 当前观测所在的本地日期 `YYYY-MM-DD`，取 `current.time` 的前 10 个字符（`timezone=auto` 时即该地点的"今天"）；缺失则 `null` |
| `apparent_temperature` | `float?` | 体感温度（单位同 `temperature_unit`）；缺失则 `null` |
| `wind_speed` | `float?` | 10 米风速，**恒为 km/h**（与温度单位无关）；缺失则 `null` |
| `wind_direction` | `int?` | 10 米风向，气象角度（风的**来向**，0/360 = 北，90 = 东）；缺失则 `null` |

> `date` / `apparent_temperature` / `wind_*` 均可空：缺失只让对应的 UI 行不显示，**不**让整份报告失败（与 `temperature` / `weather_code` 必需不同）。风力等级与风向文字不入模型，由 §7.4 的纯函数在 UI 层派生。

| WeatherDay 字段 | 类型 | 说明 |
|------|------|------|
| `date` | string | `YYYY-MM-DD` |
| `temp_max` / `temp_min` | float | 当日最高/最低温 |
| `weather_code` | int | WMO code |
| `description` | string | 文案 |
| `precipitation_probability_max` | `int?` | 最大降水概率 |

### 5.5 ClockConfig

| 字段 | 类型 | 说明 |
|------|------|------|
| `label` | string | 显示名（如"北京"） |
| `tz` | string | IANA tz id（如 `Asia/Shanghai`） |
| `lunar` | bool | 可选，缺省 `false`。为 `true` 且该条目被选为主时钟（§9.4）时，在其日期下显示中文农历（§9、§9.3）。内置缺省时钟列表中 `Beijing` 为 `true` |

### 5.6 PomodoroPhase / PomodoroState / PomodoroView（番茄钟，详见 §11）

`PomodoroPhase` 枚举取值：`Idle` / `Focus` / `Break` / `FocusEnded` / `BreakEnded`
（`*Ended` = 时间已到、等用户确认的**超时提醒态**，UI 据此闪烁图标）。

| PomodoroState 字段 | 类型 | 说明 |
|------|------|------|
| `phase` | `PomodoroPhase` | 当前阶段 |
| `phase_started_at` | `int?`(unix 秒) | 当前时段开始时刻；`Idle` 为空；`*Ended` 保留为原时段开始时刻 |
| `focus_secs` | int | 专注时长。UI 层仅在 `phase == Idle` 时从配置（`focus_minutes * 60`）写入，进行中的时段冻结此值（§11.3） |
| `break_secs` | int | 休息时长，规则同 `focus_secs`（`break_minutes * 60`） |

| PomodoroView 字段 | 类型 | 说明 |
|------|------|------|
| `phase` | `PomodoroPhase` | 透传 |
| `remaining_secs` | int | `Focus`/`Break`: `max(0, duration - elapsed)`；`*Ended` / `Idle`: `0` |
| `elapsed_secs` | int | `Focus`/`Break`: `now - phase_started_at`；`*Ended`: 冻结为 `duration`；`Idle`: `0` |
| `overtime_secs` | int | `*Ended`: `now - phase_started_at - duration`（≥0）；否则 `0` |
| `progress` | float | `Focus`/`Break`: `clamp(elapsed / duration, 0, 1)`；`*Ended`: `1`；`Idle`: `0` |
| `alerting` | bool | `phase ∈ { FocusEnded, BreakEnded }` |

### 5.7 网络健康模型（详见 §12）

| ProbeStats 字段 | 类型 | 说明 |
|------|------|------|
| `sent` / `received` | int | 发出 / 收到的样本数 |
| `loss_pct` | float | 丢包率 %（0.1 精度） |
| `rtt_min_ms` / `rtt_median_ms` / `rtt_max_ms` | `float?` | 最小 / 中位 / 最大往返时延（ms，0.1 精度）；`received == 0` 为空 |
| `jitter_ms` | `float?` | 抖动（相邻样本差绝对值均值，ms）；`received < 2` 为空 |

| TargetResult 字段 | 类型 | 说明 |
|------|------|------|
| `label` | string | 显示名（网关固定为 `Gateway`） |
| `group` | `ProbeGroup` | `Gateway` / `Domestic` / `Overseas` / `Home` |
| `method` | `ProbeMethod` | `Icmp`（仅网关）/ `Http` / `Tcp` |
| `target` | string | 网关 IP / URL / `host:port` |
| `stats` | `ProbeStats?` | 采样统计；采集前置失败（如取不到网关）为空 |
| `error` | `string?` | 失败原因一行 |

| GroupSummary 字段 | 类型 | 说明 |
|------|------|------|
| `group` | `ProbeGroup` | 组 |
| `sent` / `received` / `loss_pct` | int / int / float | 全组累计 |
| `best_label` | `string?` | 中位延迟最低且 `received > 0` 的目标 |
| `median_ms` / `jitter_ms` | `float?` | 取自最佳目标 |

| NetworkReport 字段 | 类型 | 说明 |
|------|------|------|
| `probed_at` | int(unix 秒) | 本轮完成时刻 |
| `gateway` | `TargetResult?` | 网关结果 |
| `targets` | `TargetResult[]` | 远端目标结果（配置顺序） |
| `groups` | `GroupSummary[]` | `Domestic` / `Overseas` / `Home` 中非空的组 |
| `captive` | `CaptiveState` | `NotDetected` / `Detected` / `Unknown` |
| `health` | `HealthLevel` | `Good` / `Fair` / `Poor` / `NoInternet` / `CaptivePortal` / `Offline` / `Unknown` |

| SpeedItem 字段 | 类型 | 说明 |
|------|------|------|
| `group` | string | `domestic` / `overseas` |
| `direction` | string | `down` / `up` |
| `bytes` | int | 实际传输字节 |
| `elapsed_ms` | int | 计时（口径见 §12.6） |
| `mbps` | `float?` | `throughput_mbps(bytes, elapsed_ms)` |
| `error` | `string?` | 该步失败原因 |

`SpeedTestReport`：`{ started_at: int, finished_at: int?, items: SpeedItem[] }`。链路信息（Wi-Fi / VPN / 代理，§12.7）是 UI 层展示数据，不属于跨端模型。

### 5.8 各端类型示意（同一模型，各自原生）

```rust
// Rust（app-linux）
pub enum RepoState { Clean, Dirty, NeedsPush, NeedsPull, Diverged, NoUpstream, Error }

pub struct RepoStatus {
    pub name: String,
    pub branch: Option<String>,
    pub ahead: u32,
    pub behind: u32,
    pub state: RepoState,
    // ... 其余字段同 §5.2
}
```

```swift
// Swift（app-macos）
enum RepoState { case clean, dirty, needsPush, needsPull, diverged, noUpstream, error }

struct RepoStatus {
    let name: String
    let branch: String?
    let ahead: Int
    let behind: Int
    let state: RepoState
    // ... 其余字段同 §5.2
}

enum PomodoroPhase { case idle, focus, brk, focusEnded, breakEnded }

struct PomodoroState {
    var phase: PomodoroPhase
    var phaseStartedAt: Int?   // unix 秒
    var focusSecs: Int
    var breakSecs: Int
}
```

```csharp
// C#（app-windows）
public enum RepoState { Clean, Dirty, NeedsPush, NeedsPull, Diverged, NoUpstream, Error }

public sealed record RepoStatus(
    string Name,
    string? Branch,
    int Ahead,
    int Behind,
    RepoState State
    // ... 其余字段同 §5.2
);

public enum PomodoroPhase { Idle, Focus, Break, FocusEnded, BreakEnded }

public sealed record PomodoroState(
    PomodoroPhase Phase,
    long? PhaseStartedAt,      // unix 秒
    int FocusSecs,
    int BreakSecs
);
```

## 6. 逻辑接口（各端各自实现，非跨语言调用）

下列是各端都需实现的**逻辑接口**，用语言无关签名描述。各端用原生语言实现对应函数/方法；**异步与线程调度由各端自行包装**（Rust 用后台线程，Swift 用 `Task`/`DispatchQueue`，C# 用 `Task` + `DispatcherQueue` 回 UI 线程），不属于本接口的一部分。

```text
load_config(path?: string) -> Config | ConfigError
    加载并校验配置；文件缺失返回默认配置。

collect_snapshot(config: Config) -> DashboardSnapshot
    采集一次完整快照（git + chezmoi + weather）。
    永不整体失败：单项失败收敛进对应字段的 error / weather_error。

collect_repos(config: Config) -> RepoStatus[]
collect_chezmoi(config: Config) -> ChezmoiStatus?
fetch_weather(config: Config) -> WeatherReport | WeatherError
    可选的细粒度接口，供 UI 局部刷新。

check_environment() -> { git: string?, chezmoi: string? }
    探测 git/chezmoi 是否可用及版本，None/空 表示未找到。

add_repo(config_path: string, raw_path: string, name?: string) -> ok | ConfigError
remove_repo(config_path: string, target: string) -> ok | ConfigError
update_repo(config_path: string, target: string, new_raw_path: string, new_name?: string) -> ok | ConfigError
    按 §4.1 的文本级编辑写回配置文件（只动 [[repos]] 块）。target 为展开后的路径。
    文本变换部分是纯函数，各端用单测锁定"其余行逐字不变"。

allowed_actions(state: RepoState) -> { pull: bool, push: bool, fetch: bool }
    纯函数：给定仓库汇总状态，返回该显示哪些操作按钮（见 §7.5）。
    由 repo-actions 测试向量锁定（§10）。

run_repo_action(repo: RepoConfig, action: RepoAction) -> GitActionResult
    执行一个显式的安全同步操作（见 §7.5、ADR-011）。RepoAction ∈ { Pull, Push, Fetch }。
    有副作用、走网络；永不 panic，失败收敛进 GitActionResult.error。
    RepoAction 取值 UI 层不得越界（只在 allowed_actions 允许时调用）。

pomodoro_view(state: PomodoroState, now: int) -> PomodoroView
    纯函数：从状态 + 当前时刻推导展示数据（见 §11.2）。
    由 pomodoro 测试向量锁定（§10.2）。

pomodoro_reduce(state: PomodoroState, event: PomodoroEvent, now: int) -> PomodoroState
    纯函数：状态迁移。PomodoroEvent ∈ { StartFocus, StartBreak, Stop, Tick }。
    迁移规则见 §11.3；由 pomodoro-transition 测试向量锁定（§10.2）。
    focus_secs / break_secs 始终从最新配置注入，不随事件改变。

parse_ping(text: string) -> { sent: int, rtts_ms: float[] } | ParseError
probe_stats(sent: int, rtts_ms: float[]) -> ProbeStats
probe_group_summary(group: ProbeGroup, results: { label, stats: ProbeStats }[]) -> GroupSummary?
classify_captive(status: int, body: string) -> CaptiveState
network_health(input: { path_available, captive, gateway?, domestic?, overseas? }) -> HealthLevel
throughput_mbps(bytes: int, elapsed_ms: int) -> float?
    网络健康的纯函数（§12.3–§12.6），分别由 ping-output / probe-stats / probe-group /
    captive-portal / network-health / throughput 测试向量锁定（§10.2）。

probe_network(config: Config) -> NetworkReport
    跑一轮轻量探测（网关 + 全部目标 + Captive），永不整体失败，单项失败落在对应 TargetResult.error。
run_speedtest(config: Config, on_step: callback) -> SpeedTestReport
    顺序跑 4 步测速（§12.6），单步失败落在 SpeedItem.error。
```

`GitActionResult`：`{ action: RepoAction, ok: bool, summary: string, error: string? }`
（`summary` 为面向用户的一行结果，如 `Fast-forwarded to <short-sha>` / `Everything up-to-date`；失败时 `error` 为 git stderr 首行）。

错误分类（语义需一致，各端用原生错误类型表达）：`Config` / `Io` / `CommandNotFound` / `Network` / `Parse`。

总则：**单项失败不拖垮整体**。`collect_snapshot` 永远返回快照，失败信息落在对应字段，UI 局部降级。

## 7. 状态采集与派生规则

### 7.1 Git 采集流程

对每个仓库依次执行（均带超时）：

1. 校验是 git 工作区：`git -C <path> rev-parse --is-inside-work-tree`，否则 `error` 置原因、`state=Error`。
2. 若 `fetch_remote`：`git -C <path> fetch --quiet`（失败仅记 `error`，不中断，沿用上次 behind）。成功更新 `last_fetch_at`。
3. 分支与 ahead/behind：解析 `git -C <path> status --porcelain=v2 --branch` 的 `# branch.head` / `# branch.upstream` / `# branch.ab +A -B`；无 `# branch.upstream` 行则视为无 upstream。
4. 工作区统计：从 porcelain v2 条目计数 `staged` / `modified` / `untracked` / `conflicted`。
5. 按 §7.2 派生 `state`。

porcelain v2 计数规则（精确）：
- 行首 `1`/`2`（普通变更/重命名）：字段 `XY` 中 `X` 非 `.` 计入 `staged`；`Y` 非 `.` 计入 `modified`。
- 行首 `u`（unmerged）：计入 `conflicted`。
- 行首 `?`：计入 `untracked`。
- 行首 `!`（ignored）：不计入任何计数。

### 7.2 RepoState 派生（决策表，按序匹配，命中即止）

> `state` 是面向用户的**单一汇总标签**，取"最该先处理的一项"。ahead/behind 与各计数字段始终完整保留，供 UI 展开显示。

| 序 | 条件 | state |
|----|------|-------|
| 1 | `error` 非空 或 非 git 工作区 | `Error` |
| 2 | `conflicted+staged+modified+untracked > 0` | `Dirty` |
| 3 | 无 upstream | `NoUpstream` |
| 4 | `ahead>0` 且 `behind>0` | `Diverged` |
| 5 | `behind>0`（且 `ahead==0`） | `NeedsPull` |
| 6 | `ahead>0`（且 `behind==0`） | `NeedsPush` |
| 7 | 其余 | `Clean` |

设计理由：用户核心痛点是"出门前怕漏提交/漏推"，故**未提交改动（Dirty）优先级最高**（除采集错误外）——工作区未干净时，先提示提交，谈推拉意义不大。工作区干净后再依次看远程关系。该表无歧义，由 `repo-state` 测试向量锁定（§10）。

### 7.3 chezmoi 采集

仅当 `chezmoi.enabled`：
1. 探测源目录：配置给定则用之，否则 `chezmoi source-path`。
2. 待应用差异：解析 `chezmoi status`（每行：状态码 + 路径）为 `ChezmoiEntry[]`。
3. 源仓库同步：对源目录复用 §7.1/§7.2 的 git 逻辑，得到 `source_repo`，从而判断"未提交/未 push/需 pull 的配置"。
4. 任一步失败记入 `ChezmoiStatus.error`。

### 7.4 天气采集

1. 若配置为地点名，先调 geocoding API 解析经纬度（可内存缓存）。
2. 调 `forecast` API 取 `current` + `daily`，组装 `WeatherReport`。请求参数：
   - `current=temperature_2m,weather_code,apparent_temperature,wind_speed_10m,wind_direction_10m`
   - `daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max`
   - `forecast_days = 配置 forecast_days + 1`（多要的一天是"今天"，供左侧显示今日最高/最低；右侧仍显示完整的 `forecast_days` 天。Open-Meteo 上限 16，故请求值取 `min(forecast_days + 1, 16)`）
   - `temperature_unit = 配置值`，`wind_speed_unit=kmh`（固定），`timezone=auto`
3. WMO weather code → 文案映射表（各端共享同一映射，见 §10）。
4. 网络/解析失败 → `Network`/`Parse` 错误，被 `collect_snapshot` 收敛到 `weather_error`。
5. **请求内重试**：单个 HTTP 请求（geocoding / forecast）遇到**瞬时传输错误**——TLS 握手失败、连接中断、无法连接主机、DNS 失败、暂时无网络——立即重试，最多再试 2 次，间隔 1s、3s。**超时不重试**（避免单次采集超出超时预算）；HTTP/解析错误不重试。动机：唤醒或切换网络（Wi-Fi / VPN / 代理 TUN）后的几秒内，TLS 握手常偶发失败（macOS 文案 `A TLS error caused the secure connection to fail.`），一次失败不应让天气挂红到下次定时刷新。
6. geocoding 结果按地点名做**进程内缓存**（地点的经纬度不变），只有首次刷新付出这次请求。

#### 7.4.1 天气派生纯函数（UI 层调用，由 `wind/`、`weather-json/` 向量锁定）

**`wind_beaufort(speed_kmh: float) -> int`**（蒲福风级 0–12）：按 WMO / GB/T 28591 的 m/s 下限换算成 km/h（×3.6）后的**字面常量**比较，避免各端做除法产生浮点分歧：

| 级 | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 |
|----|---|---|---|---|---|---|---|---|---|---|----|----|----|
| 下限 km/h（`>=`） | — | 1.08 | 5.76 | 12.24 | 19.8 | 28.8 | 38.88 | 50.04 | 61.92 | 74.88 | 88.2 | 102.6 | 117.72 |

级数 = 满足 `speed_kmh >= 下限` 的下限个数（12 级封顶；负数视为 0 级）。

**`wind_compass(direction_deg: int) -> string`**（8 方位，英文缩写）：先规范化 `d = ((direction_deg % 360) + 360) % 360`，再 `index = floor((d + 22.5) / 45) % 8`，取 `["N","NE","E","SE","S","SW","W","NW"][index]`。风向是整数度，故 `338…22` → `N`，`23…67` → `NE`，依此类推（`x.5` 的理论边界整数取不到）。这是风的**来向**（`NW` = 西北风）。

**`precip_kind(weather_code: int, temp_max: float, temperature_unit) -> "rain" | "snow"`**（降水图标用水滴还是雪花）：WMO code 本身已说明降水类型，优先用它；只有 code 不含降水信息时才看温度。
1. code ∈ `{71, 73, 75, 77, 85, 86}`（降雪 / 雪粒 / 阵雪）→ `snow`；
2. code ∈ `{51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82, 95, 96, 99}`（毛毛雨 / 雨 / 冻雨 / 阵雨 / 雷暴）→ `rain`（冻雨落下时是液态，仍算雨）；
3. 其他 code（晴 / 云 / 雾等）→ 当日最高温 `<= 0 °C` 为 `snow`，否则 `rain`（`temperature_unit == "fahrenheit"` 时阈值为 `32 °F`）。
左区"今天"用 `today` 的 code 与最高温；`today` 缺失时用 `current.weather_code` 与 `current.temperature`。

**`split_days(report) -> (today: WeatherDay?, upcoming: WeatherDay[])`**：
- `current.date` 非空：`today` = `daily` 中 `date == current.date` 的那一项（没有则 `null`，例如今天那项因缺字段被丢弃）；`upcoming` = `daily` 中 `date > current.date` 的项（`YYYY-MM-DD` 按字符串比较即按日期比较），保持原顺序。
- `current.date` 为空：回退为 `today = daily` 第一项（若有），`upcoming` = 其余项。
- UI 再把 `upcoming` 截到 `forecast_days` 项。截断属 UI 层，不进向量。

### 7.5 仓库同步操作（写，见 ADR-011）

面板在只读展示之外，提供三个**显式的安全同步操作**。它们都不可能让仓库进入需要人工善后的状态：`pull` 只允许快进，`push` 只在本地纯领先时提供，`fetch` 完全不碰工作区。**明确不做** commit / 非 ff 的 merge / rebase / 冲突解决 / stash / `push --force` / 分支切换 / 任何交互式操作。

#### 命令（均带超时，超时值取 `general.command_timeout_secs`）

| RepoAction | 命令 | 说明 |
|------------|------|------|
| `Pull` | `git -C <path> pull --ff-only` | 只能快进；不能快进时**不改动任何东西**直接非零退出 |
| `Push` | `git -C <path> push` | 推送当前分支到其 upstream；被拒时干净失败，不动本地 |
| `Fetch` | `git -C <path> fetch --quiet` | 只更新远程跟踪引用 |

#### 按钮显隐规则（`allowed_actions`，纯函数，按 `RepoState` 决定）

| RepoState | pull | push | fetch | 理由 |
|-----------|:----:|:----:|:-----:|------|
| `Clean` | ✗ | ✗ | ✓ | 无差距，只保留手动 fetch |
| `NeedsPull` | ✓ | ✗ | ✓ | `behind>0` 且 `ahead==0` → 一定能 ff |
| `NeedsPush` | ✗ | ✓ | ✓ | `ahead>0` 且 `behind==0` → 一定能 push |
| `Diverged` | ✗ | ✗ | ✓ | ahead 与 behind 同时 >0，需用户自行决定 rebase/merge |
| `Dirty` | ✗ | ✗ | ✓ | 先处理未提交改动 |
| `NoUpstream` | ✗ | ✗ | ✓ | 无 upstream，pull/push 无目标 |
| `Error` | ✗ | ✗ | ✗ | 连是不是 git 工作区都没确认 |

> 该表由 `docs/test-vectors/repo-actions/` 锁定（§10.2），各端按钮显隐必须一致。

> **Fetch 按钮的额外条件**：`allowed_actions.fetch` 表示"该状态下 fetch 是安全操作"，但 **Fetch 按钮仅在 `general.fetch_remote == false` 时才渲染**。`fetch_remote == true`（默认）时，每次刷新（启动 / 手动 / 定时 / 增删改仓库）已按 §7.1 对每个仓库自动 `git fetch --quiet`，独立的手动 Fetch 按钮是冗余的。此条件依赖全局配置而非 `RepoState`，属 UI 渲染规则（见下方执行语义 7），不进测试向量。Pull / Push 按钮不受 `fetch_remote` 影响。

#### 执行语义（UI 层，各端一致）

1. **后台执行**：操作在后台线程/队列跑，不阻塞 UI；执行期间该行的操作按钮禁用，显示进行中文案（`Pulling…` / `Pushing…` / `Fetching…`）。
2. **仅限允许的操作**：UI 只在 `allowed_actions` 为该状态放行时才发起对应操作。
3. **操作后重采该行**：操作结束后，立即对该仓库重新执行一次 §7.1/§7.2 采集，用结果刷新该行的状态徽标与计数。
4. **结果提示**：该行显示一行简短结果——成功用 `GitActionResult.summary`（绿），失败用 `error`（红，git stderr 首行）。放在 **name 那一行的行内**（branch 之后、操作按钮之前），过长省略号截断、hover 看全文——不另起一行，避免行高参差。此提示在**下一次整体刷新**（Refresh 按钮 / 定时 / 增删改仓库）时清除；操作后的定向重采不清除它。
5. **失败降级**：操作失败只影响该行（延续 §2）；`pull --ff-only` / `push` 失败均无本地副作用，用户可据提示自行到终端处理。网络超时后 push 可能已在远端部分完成，此时步骤 3 的重采会显示真实状态。
6. **与整体刷新的关系**：单行操作不改变 §8.1 的代际 token；正在整体刷新（`refreshing==true`）时，操作按钮一并禁用。
7. **Fetch 按钮的渲染条件**：仅当 `general.fetch_remote == false` 时渲染 Fetch 按钮（理由见上方显隐表下的说明）。各端在配置变化后（含启动、配置重载）都要同步这个条件。

## 8. 刷新策略（UI 负责）

- **启动**：`check_environment` 给出 git/chezmoi 缺失提示 → 后台执行 `collect_snapshot` → 渲染。
- **手动刷新（整体）**：界面提供刷新按钮，重采全部仓库 + 天气。
- **手动刷新（单行）**：每个仓库行提供一个小的刷新按钮，只重采该行——用户明确知道自己动过哪个仓库时，不必为一个仓库触发整屏刷新。语义见 §8.1 末尾的"定向单行采集"。
- **后台定时**：按 `refresh_interval_secs` 周期触发（UI 计时器），`0` 则仅手动。
- **天气失败重试**：天气采集失败（§7.4 步骤 5 的请求内重试也已用尽）后，不等下一个 `refresh_interval_secs` 周期，而按退避单独重采天气：60s、120s、240s……封顶为 `refresh_interval_secs`（为 `0` 时不封顶，上限 64 分钟）；任一次成功即清零退避。网络路径变化（§12.8 的路径监视，去抖后）且当前有 `weather_error` 时，立即重采一次天气。期间保留上次成功的报告，只附带错误文案（§9 第 4 项）。
- **时钟**：UI 每秒/每分本地刷新，独立于快照采集。
- **耗时隔离**：所有采集在后台线程/队列执行，避免阻塞 UI；展示"上次刷新时间"与各仓库 `last_fetch_at`，让用户识别数据新鲜度。
- **增量更新**：仓库列表不等全部采集完再整体替换，而是**每采完一个仓库就更新那一行**，详见 §8.1。

### 8.1 仓库增量刷新契约（各端一致，见 ADR-010）

一次**整体**"刷新仓库"（启动 / 顶部手动按钮 / 定时 / 增删改仓库后）按下述语义执行。它是 **UI 层的调度策略**，不改变 §7.1/§7.2 的采集与派生结果，因此不在测试向量（§10）覆盖范围内，但各端必须实现同一套可观察行为：

| # | 规则 | 说明 |
|---|------|------|
| 1 | **并发上限 4** | 用最多 4 个并发单元采集（Linux：worker 线程池；macOS：`OperationQueue`；Windows：`Task` + `SemaphoreSlim(4)`）。上限同时约束线程数、并发 git 子进程数与同时对外的 fetch 连接数 |
| 2 | **行序稳定** | 刷新开始时先按**配置顺序**建好全部行，结果按行索引回填；行的顺序与完成先后无关 |
| 3 | **种子行** | 建行时沿用上一轮同 `path` 的数据（新增仓库用空占位），避免列表闪空；`name` 按最新配置刷新 |
| 4 | **"采集中"徽标** | 尚未出结果的行，状态徽标显示中性的"采集中"（灰，见 §9），不显示上一轮的旧状态结论 |
| 5 | **代际 token** | 每轮刷新分配自增 token，只接受携带当前 token 的结果；被新一轮取代的旧结果丢弃（手动与定时刷新叠加时不互相覆盖） |
| 6 | **收尾语义** | `refreshing`（按钮"刷新中"/禁用）持续到**最后一行**落地；`last_updated` 每落地一行更新一次；仓库列表为空时立即结束 |

单个仓库采集失败或超时，只影响它自己那一行（落为 `RepoState::Error` + `error`），其余行照常更新——即 §2"单项失败不拖垮整体"在时间维度上的延伸：**单项慢也不拖垮整体**。

天气采集独立于仓库刷新，各自降级，互不阻塞。

**定向单行采集**：以下两种场景都对**单个**仓库行执行一次"重采并回填该行"，而**不**触发整体刷新：

1. §7.5 的"操作后重采该行"——Pull / Push / Fetch 结束后自动重采。
2. §8 的"单行手动刷新按钮"——用户点该行的小刷新按钮时。

两者共同的语义：

- **不分配新代际 token**，直接按 `path` 定位并回填该行，其余行不受影响；被并行的整体刷新覆盖是允许的（整体刷新携带更新的 token，是更权威的结果）。
- 采集用与整体刷新相同的参数：`fetch_remote == true` 时该行也 `git fetch --quiet`（区别于 §7.5 步骤 3——那里 pull/push/fetch 已刷过 refs，故重采传 `fetch_remote=false`）。
- 采集期间该行的**所有**按钮（Pull / Push / Fetch / 单行刷新）禁用并显示进行中文案；正在整体刷新（`refreshing==true`）时这些按钮也一并禁用，二者不会并发写同一行。
- 单行手动刷新会**清除该行上一次的操作结果提示**（§7.5 步骤 4 的行内提示）——它是用户对该行状态的一次主动重置；§7.5 的自动重采则保留该提示。
- 单行采集**不**更新"整体刷新中"（`refreshing`）状态，但**会**更新 `last_updated`。

## 9. UI 设计要点（各端一致的信息架构）

**UI 语言**：各端所有用户可见文案一律**英文**（AGENTS.md 核心约束 8）。本文档用中文撰写，但其中出现的 UI 文案以英文原文为准。**唯一例外：农历日期只用中文**（如 `丙午年 十月廿六`，见下方时钟子区域与 §9.3）——农历译成英文没有意义。

**顶部标签切换**：主窗口顶部居中放分段控件 `[ Dashboard | Network | Repos ]`（ADR-014、[ADR-016](architecture/adr-016-repos-tab.md)），**不再放大号应用名标题**（与窗口标题重复，白占高度）。`network.enabled == false` 时只有 `[ Dashboard | Repos ]`。启动默认选中 `Dashboard`。
- `Dashboard`：下方第 1、4 项（Now + Weather），从上到下。两张卡的内容使用**同一内边距**（16pt），左边缘落在同一条竖线上；窗口默认尺寸贴合内容（macOS 920×520pt）。
- `Network`：见 §12.8。
- `Repos`：下方第 2、3 项（Repos + chezmoi）。**需关注计数**：`Repos` 段的文案带上需要处理的仓库数，写作 `Repos (2)`，为 0 时只写 `Repos`。计入的状态：`Dirty` / `NeedsPush` / `NeedsPull` / `Diverged` / `Error`；**不计** `Clean`、`NoUpstream`（本地分支没推过很常见，计入就成了噪音）。采集中的行沿用上次结果计数；首次采集、尚无结果的占位行不计（否则启动时计数会闪一下）。仓库在后台照常按 §8 刷新，与当前停在哪个标签页无关。

信息条目共 5 项（§1 概述 1–5），分属上述标签页，各项如下（布局细节可各端适配）：

1. **当下（Now）**（置顶）：一张卡，左半**番茄钟**、右半**时钟**——都是"瞬时状态"（见 [ADR-013](architecture/adr-013-now-panel-merge.md)）。
   - **番茄钟子区域**：**环形进度环**（直径约 120pt，描边**向内**画，环的外缘恰好落在卡片 16pt 内边距线上；进度 = §11.2 的 `progress`，环色随 phase；`*Ended` 整环填满并变色），**环内**上下两行居中：上为 phase 标签（小号、全大写、环色：`IDLE` / `FOCUS` / `BREAK` / `FOCUS DONE` / `BREAK DONE`），下为大号时间（系统正文字体 + 等宽数字，**不用** SF Mono 这类等宽字体——其带点的 `0` 在大字号下杂乱；剩余 `mm:ss`；`*Ended` 显示 `+mm:ss` 超时；`Idle` 用次要色显示**即将开始的专注时长** `pomodoro.focus_minutes:00`，如 `25:00`——预告点主按钮会发生什么，而不是看起来像没加载的 `--:--`）。环右侧是主按钮，**其垂直中心对准圆环中心**；`Stop` 浮在主按钮下方、不参与这一对齐：
     - **主切换按钮**（ADR-012 「Next」）：全应用点击最频繁的控件，做成**大号胶囊按钮**——高约 44pt（macOS 推荐的大点击区域）、宽约 168pt，图标 + 文字（`Start focus` 配播放图标、`Start break` 配咖啡杯图标），填充色 = 它将进入的阶段的颜色（`Start focus` 绿、`Start break` 蓝），`*Ended` 时改用当前告警色（红 / 橙）以示必须确认。文案与事件由 phase 决定：`Focus`/`FocusEnded` → `Start break`（发 `StartBreak`），其余 phase（`Idle`/`Break`/`BreakEnded`）→ `Start focus`（发 `StartFocus`）；在 `*Ended` phase 点它同时完成"确认"。**键盘快捷键 `⌘↩`**（主窗口在前台时）等同点击主按钮，按钮的 hover 提示写明，如 `Start focus (⌘↩)`。
     - `Stop`：降为主按钮下方的小号无边框文字按钮（带停止图标）。`Idle` 时**隐藏但保留占位**（不可点、无障碍树中也隐藏），避免开始专注后布局跳动。
     `pomodoro.enabled == false` 时番茄钟子区域隐藏，卡片退化为纯时钟。详见 §11。番茄钟放在最上面是因为它是唯一需要主动操作的部分，其余都是只读监视；`*Ended` 高亮边框与空闲提醒的琥珀提示**只作用于番茄钟子区域**，不波及右半时钟。
   - **时钟子区域**：实时更新。**主时钟 = 显示时区（`general.display_timezone`）的时钟**，按 §9.4 从 `[[clocks]]` 选取（缺省配置即 `Beijing`）；其余 `[[clocks]]` 条目按配置顺序作为副时钟。
     - **主时钟**：label；大号时间 `HH:mm:ss`（与番茄钟一样用系统正文字体 + 等宽数字，副时钟同）；**完整日期** `Fri, Dec 4, 2026`（英文星期缩写、月份缩写，`en_US_POSIX`），字号与对比度足以一眼读清（macOS：`callout`、次要色，而非最淡的 tertiary 小字）；若该时钟 `lunar = true`（§5.5），日期下再一行**中文农历** `丙午年 十月廿六`（§9.3），样式同日期。
     - **其余时钟**：在主时钟右侧**竖排成一列**（label + 常规字号时间，逐个上下排列），这一列的顶端与主时钟的 label 行对齐，整体高度接近主时钟，避免单个副时钟"悬空"；**日期只在与主时钟的本地日期不同时显示**，写作 `Thu · -1 day` / `Sat · +1 day`（该时钟本地星期缩写 + 与主时钟的日差），平时不重复显示日期。
   - **落地状态**：macOS 已按此合并（ADR-013），Windows 按此实现（ADR-015）；**Linux Slint 主窗口待跟进**——在跟进前可保留"番茄钟单行置顶 + 时钟单独卡"，只要信息顺序不变（§9 允许布局各端适配）。KDE plasmoid（`app-linux/plasmoid/`）是面板小组件、对应 macOS 菜单栏项，已把北京时钟 + phase 并在一起，不受本条影响。
2. **Repos**（`Repos` 标签页）：分区标题行有 `Manage…`（打开 §4.1 的 `Manage repos` 对话框）与整体 `Refresh` 按钮。列表/卡片，显示 name、branch、状态徽标（颜色区分 Clean/Dirty/NeedsPush/NeedsPull/Diverged/NoUpstream/Error），可展开看 ahead/behind 与文件计数；显示 `last_fetch_at`。每行按 §7.5 的 `allowed_actions` 显示 Pull / Push 按钮（Fetch 按钮仅在 `general.fetch_remote == false` 时显示，见 §7.5）：执行期间禁用并显示进行中文案，结束后自动重采该行并在 name 那一行**同行内**显示一行结果（成功绿 / 失败红，过长则省略号截断、hover 看全文），不另占纵向空间以免行高参差；结果在下次整体刷新时清除。每行还有一个小的**单行刷新图标按钮**（双箭头循环图标；刷新中转圈/半透明），只重采该行（见 §8、§8.1 的"定向单行采集"），任何状态下都可用（含 `Error` 行）。
3. **chezmoi**（`Repos` 标签页，在 Repos 之下）：源仓库同步徽标 + 待应用差异列表；未启用则隐藏或灰显。
4. **Weather**（`Dashboard`，Now 之下）：一张卡，按 §7.4.1 `split_days` 拆成**今天**与**未来 N 天**两个视觉上明确区分的区域（图标来自 WMO code 映射）：
   - **区分方式**：两区各有一个小号全大写的区标题——左 `TODAY · DALIAN`（地点名并入区标题）、右 `NEXT 5 DAYS`（数字 = 实际显示的天数）；左区放在一块浅色底的内嵌圆角块里（"此刻"），右区无底色（"之后"），两区之间留出明显间距。卡片**不再有** `Weather` 标题行——与 Now 卡一致，都由卡内的小号全大写区标题引导。
   - **左区（今天）**，从上到下：
     - 当前天气图标 + **当前温度**（全卡最大字号，带单位，如 `10.6°C`）；
     - 文案（如 `Overcast`）；
     - `H 10.7°  L 1.2°`：今日最高 / 最低（来自 `today`），正文字号、加粗；
     - 一组带图标的细节行（次要色、同一字号、图标列对齐），**某项数据缺失就整行不显示**：`Feels like 8.4°`（体感）、`SW 2 · 8 km/h`（风：`wind_compass` + `wind_beaufort` + 风速四舍五入到整数 km/h；无风向时为 `2 · 8 km/h`；hover 显示完整说明 `Wind from SW (231°) · Beaufort force 2 · 7.6 km/h`，正文不出现 `Force` 字样）、`Precip 6%`（今日最大降水概率，图标与颜色规则同右区）。
     - 底部常驻一行次要色小字 `Updated 9 min ago`（次要色而非最淡的 tertiary：次要信息靠小字号表达，对比度仍须可读）（§9.4 `relative_age`，随时间自动更新），让用户知道数据新鲜度（§8）；hover 显示显示时区下的绝对时刻 `Updated 16:41 (Beijing)`；出错时变为 `Updated 9 min ago · retrying`，hover 另附完整错误文案。
   - **右区（未来 N 天）**：只显示 `upcoming`，不含今天，最多 `forecast_days` 项；**一天一行**，各行等高、按列对齐：
     - 日期：第一项若是今天的下一天写 `Tomorrow`，其余写 `Sun 12/06`（英文星期缩写 + `MM/dd`，按公历由 `date` 推出，与时区无关）；
     - 天气图标（**固定宽高**，雨雪图标不得把行撑高；文案如 `Moderate drizzle` 放进 hover 提示）；
     - 降水概率：图标 + `56%`（无数据则留空，列宽不变）。图标按 §7.4.1 `precip_kind`：`rain` 用水滴、`snow` 用雪花。**概率 `< 20%` 图标与文字都用次要灰色；`>= 20%` 图标用蓝色、文字用正文色并加粗**，让真正可能下雨 / 雪的日子跳出来。文字**不用蓝色**——蓝色在区间条上表示"冷"，同一颜色不表达两种意思；
     - 最低温、**温度区间条**（最宽约 240pt，窗口再宽也不拉长，多余宽度留在表格右侧）、最高温：区间条的横轴取所有显示天的最低最低温 ~ 最高最高温，每行在其上画出当天 `[temp_min, temp_max]` 一段，几天之间的升降温一眼可见。**颜色对应绝对温度**而非条内相对位置：先把温度换成 °C（华氏 `(F-32)×5/9`），再按固定色标插值——`-20` 靛 `#5856D6`、`-10` 蓝 `#007AFF`、`0` 青 `#32ADE6`、`10` 绿 `#34C759`、`18` 黄 `#FFCC00`、`26` 橙 `#FF9500`、`34` 红 `#FF3B30`，两端外取端点色。渐变铺满整条横轴，每行只露出自己那一段——冷天整段偏蓝，暖天偏橙。
   - **数字格式**：温度一律**保留数据源的精度**——Open-Meteo 温度为 1 位小数，各端固定按 1 位小数显示（`9.0°`、`-1.8°`），不取整。**单位符号只在当前温度上出现一次**（`°C` / `°F`），其余温度只写 `°`。
   - **出错**：有上次成功的报告时，保留该报告，左区底部那行变为 `Updated 9 min ago · retrying`，完整错误文案放进 hover 提示，不显示红字；从未成功过时，才用红字直接显示错误文案。

颜色语义（各端一致）：绿=Clean、黄=NeedsPush/NeedsPull/Dirty、红=Diverged/Error、灰=NoUpstream/未配置/采集中（§8.1）；番茄钟 `FocusEnded` 用红、`BreakEnded` 用橙（§11.4）。

### 9.1 常驻图标与主窗口生命周期

应用启动后在系统托盘 / 菜单栏放一个**常驻图标**（macOS `NSStatusItem`、Linux StatusNotifierItem、Windows 通知区域图标），
只要进程在运行就一直存在，**与 `pomodoro.enabled` 无关**（番茄钟关闭时它只是不再随 phase 变化）。

**通用行为**：
- **单击（Windows 为左键单击）唤起主窗口**：窗口已最小化则还原，已隐藏则重新显示，然后置于前台。
- **图标状态**随番茄钟 phase / 空闲提醒变化，规则见 §11.4 步骤 3 与步骤 8。
- **显示时区时间**：常驻图标展示**显示时区**（`general.display_timezone`，缺省 `Asia/Shanghai`，§9.4）的当前时间，24 小时制 `HH:mm`，在分钟翻转时更新。下表与 §11.4 中的"北京时间"均指此时间。各端展示位置不同：

| 端 | 北京时间展示 | 番茄钟状态文字 |
|----|--------------|----------------|
| macOS | 菜单栏项直接画「图标 + `HH:mm`」一张图（`*Ended` 时变成红 / 橙实心胶囊闪烁，空闲提醒时整张图琥珀色闪烁，见 §11.4 步骤 3） | 无（看图标颜色；`*Ended` 另有 Dock 角标显示超时分钟） |
| Windows | 托盘图标只有 16×16，放不下文字，**只显示图标**；北京时间放 tooltip 第一行 | tooltip 第二行 |
| Linux | StatusNotifierItem 不显示时间（北京时间由 KDE plasmoid 面板小组件显示） | SNI title / tooltip |

- **Windows tooltip 文案**（两行；`pomodoro.enabled == false` 时只有第一行）：
  - 第一行：`w_dashboard · <主时钟 label> HH:mm`（缺省 `w_dashboard · Beijing HH:mm`）
  - 第二行（与 Linux SNI 文案一致，Focus / Break 追加剩余时间）：

    | 状态 | 文案 |
    |------|------|
    | `Idle` | `Pomodoro: idle` |
    | `Idle` 且空闲提醒生效 | `Pomodoro: idle — start a focus` |
    | `Focus` | `Pomodoro: focusing · mm:ss left` |
    | `Break` | `Pomodoro: break · mm:ss left` |
    | `FocusEnded` | `Pomodoro: focus done — take a break` |
    | `BreakEnded` | `Pomodoro: break over — back to focus` |

  tooltip 文本只在内容变化时更新（`Focus` / `Break` 期间每秒变化一次）。

**右键菜单**：
- Linux：`Start focus` / `Start break` / `Stop`（`Stop` 在 `Idle` 时禁用），触发对应 `PomodoroEvent`。
- Windows：`Start focus` / `Start break` / `Stop` / 分隔线 / `Exit`。`Stop` 在 `Idle` 时禁用；`pomodoro.enabled == false` 时只有 `Exit`。`Exit` 真正退出进程。
- macOS：当前无菜单（单击即唤起窗口），可后续补齐。
- 通过菜单触发的 `StartFocus` / `StartBreak` / `Stop` 与面板按钮等价。

**主窗口生命周期**：
- 关闭主窗口**不退出应用**：番茄钟计时、托盘闪烁、定时刷新、网络探测继续运行；通过常驻图标再次唤起。
  - macOS：关闭最后一个窗口不终止应用，菜单栏项保留。
  - Windows：点标题栏关闭按钮 = **隐藏窗口到托盘**（不销毁窗口与状态，任务栏按钮随之消失）；只有托盘菜单 `Exit` 才退出。
- **单实例**（Windows）：已有实例在运行时再次启动 → 激活已有实例的主窗口，新进程立即退出。macOS 由系统保证单实例。
- 退出时（`Exit` / 系统注销）：停止所有定时器、移除托盘图标；进行中的子进程不等待，随进程结束。

### 9.2 安装与开机自启

各端提供脚本化安装（无 GUI 步骤），把应用装到用户级目录、让系统启动器能搜到，并在**登录时自动启动**；配套卸载脚本还原：

| 端 | 安装位置 | 启动器可搜 | 开机自启 | 脚本 |
|----|----------|-----------|----------|------|
| macOS | `~/Applications/WDashboard.app` | Spotlight（`mdimport` 立即建索引） | `~/Library/LaunchAgents/dev.wdashboard.app.plist`（`RunAtLoad`，`KeepAlive=false`） | `app-macos/Scripts/install-macos.sh` / `uninstall-macos.sh` |
| Windows | `%LOCALAPPDATA%\Programs\WDashboard\`（自包含发布目录） | 开始菜单快捷方式 `%APPDATA%\Microsoft\Windows\Start Menu\Programs\WDashboard.lnk` | 注册表 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` 值 `WDashboard` = exe 路径 | `app-windows/Scripts/install-windows.ps1` / `uninstall-windows.ps1` |
| Linux | `.desktop` 入口（task-spec T2.12） | 桌面环境应用菜单 | 待定 | — |

- 安装脚本可重复执行（覆盖旧版本）。Windows 运行中的 exe 文件被锁定，安装 / 卸载前须先结束正在运行的 `WDashboard` 进程。
- 自启只在用户登录时拉起一次；用户主动退出后不自动重启。
- 卸载：删除自启项、快捷方式 / 启动器入口与安装目录；**不删除用户配置文件**。

### 9.3 农历日期（主时钟，`lunar = true`）

1. **换算**：取主时钟时区下的**本地日期**，用各平台自带的中国农历历法换算出 `(cycle_year, month, day, is_leap_month)`——macOS `Calendar(identifier: .chinese)`，Windows `ChineseLunisolarCalendar`，Linux 用实现了同一套紫金山天文台历表的库或内置表。`cycle_year` 为六十甲子序号 1–60（1 = 甲子）。
2. **格式化**（纯函数 `lunar_label(cycle_year, month, day, is_leap_month)`）：`<干支>年 <月><日>`，中间一个半角空格。
   - 干支：天干 `甲乙丙丁戊己庚辛壬癸[(cycle_year-1) % 10]` + 地支 `子丑寅卯辰巳午未申酉戌亥[(cycle_year-1) % 12]`（年份按农历正月初一切换，不按立春）。
   - 月：`正月 二月 三月 四月 五月 六月 七月 八月 九月 十月 冬月 腊月`；闰月前加 `闰`（如 `闰六月`）。
   - 日：`初一…初十`、`十一…十九`、`二十`、`廿一…廿九`、`三十`。
3. **向量**：`docs/test-vectors/lunar/dates.json`，每条 `{ date, cycle_year, month, day, is_leap_month, expected }`——`date` → 前四个字段锁定步骤 1 的换算，前四个字段 → `expected` 锁定步骤 2 的格式化。覆盖正月初一、除夕（腊月廿九 / 三十）、闰月首末日、`初十` / `二十` / `廿一` / `三十`、冬月、腊月。
4. **语言**：这是 §9 "UI 一律英文"的唯一例外（AGENTS.md 约束 8）。

### 9.4 显示时区（ADR-017）

Dashboard 的时间与系统时区**解耦**：系统时区归系统，应用内展示的时间按 `general.display_timezone`（缺省 `Asia/Shanghai`）。

| 受它控制 | 不受它控制 |
|----------|------------|
| 主时钟（大字号）的时区；菜单栏 / 托盘时间（§9.1）；农历换算的本地日期（§9.3）；副时钟"日差"的参照日；天气 `Updated` 的绝对时刻（hover）；仓库 `Last updated` 与各行 `last fetch`；网络页的探测 / 测速时间；以及今后任何新增的、展示给用户的时刻 | 时钟模块里的**副时钟**（各按自己的 `tz`，本来就是有意看别的时区）；天气预报的**日期**（天气地点当地的日历日，不是时刻） |

1. **主时钟选取**（纯函数 `select_primary_clock(clocks, display_timezone) -> (primary, secondaries)`）：`primary` = `[[clocks]]` 中**第一个** `tz == display_timezone` 的条目（沿用其 `label` / `lunar`）；没有匹配则合成 `{ label: tz id 最后一段、下划线换空格（如 Asia/Ho_Chi_Minh → Ho Chi Minh）, tz: display_timezone, lunar: false }`。`secondaries` = 其余条目（去掉被选中的那一个），保持配置顺序。`[[clocks]]` 为空时同样合成主时钟、无副时钟。
2. **相对时间**（纯函数 `relative_age(now, then) -> string`，均为 unix 秒）：`d = now - then`；`d < 60`（含负数，即时钟回拨）→ `just now`；`d < 3600` → `<floor(d/60)> min ago`；`d < 86400` → `<floor(d/3600)> h ago`；否则 `<floor(d/86400)> d ago`。天气 `Updated` 用它（§9 第 4 项），绝对时刻放 hover。
3. **配置校验**：`display_timezone` 不是合法 IANA tz id → 配置错误（与 `[[clocks]]` 的 tz 校验一致）。
4. **向量**：`docs/test-vectors/display-time/primary-clock.json`、`relative-age.json`。

## 10. 行为契约与测试向量（保证各端一致的核心机制）

由于各端是独立实现（ADR-002），一致性不靠"同一份编译产物"，而靠**共享的测试向量**：用纯数据定义一组 `输入 → 期望输出`，**各端各自的测试都读同一份向量、必须得到同一结果**。

### 10.1 分层与边界

把逻辑分为两层，测试向量只锁定确定性的纯函数层：

| 层 | 性质 | 测试手段 |
|----|------|----------|
| 采集（调命令、联网） | 有副作用、不确定 | 少量 e2e 冒烟（建临时 git 仓库跑通链路，不做严格比对） |
| 解析 + 派生（纯函数） | 确定（同输入必同输出） | **测试向量（权威一致性闸门）** + 各端单元测试 |

### 10.2 测试向量内容（`docs/test-vectors/`）

每个向量是一条 `{ input, expected }` 记录，按类别分目录：

1. **git-porcelain/**：`input` = 一段 `git status --porcelain=v2 --branch` 原始文本；`expected` = 解析出的 `RepoStatus`（branch/upstream/ahead/behind/各计数）。
2. **repo-state/**：`input` = 字段组合（ahead/behind/各计数/has_upstream/error）；`expected` = 派生的 `RepoState`。须覆盖 §7.2 决策表每一行及边界。
3. **repo-actions/**：`input` = 一个 `RepoState` 名（字符串）；`expected` = `{ pull, push, fetch }` 三个布尔。须覆盖 §7.5 显隐表每一行（7 个状态）。锁定各端操作按钮显隐一致。
4. **chezmoi-status/**：`input` = `chezmoi status` 文本；`expected` = `ChezmoiEntry[]`。
5. **weather-json/**：`input` = Open-Meteo `forecast` 返回 JSON（含正常、缺字段、空 daily 等用例）；`expected` = `WeatherReport`（含降级表现）。
6. **wmo-codes**：weather_code → 文案 的完整映射表（各端共同引用，避免文案分叉）。
6d. **display-time/**：`primary-clock.json` = `[{ clocks, display_timezone, expected: { primary: {label, tz, lunar}, secondaries: [label…] } }]`，覆盖匹配首项、匹配非首项、多个匹配取第一个、无匹配合成（含下划线）、空列表；`relative-age.json` = `[{ now, then, expected }]`，覆盖 0 / 59 / 60 / 3599 / 3600 / 86399 / 86400 秒与负差（§9.4）。
6c. **precip-kind/**：`cases.json` = `[{ weather_code, temp_max, temperature_unit, expected }]`，覆盖降雪 code、降雨 / 冻雨 code、非降水 code 在 `0 °C` / `32 °F` 阈值两侧及恰好相等（§7.4.1）。
6b. **lunar/**：公历日期 → 农历分量 → 中文标签（§9.3 步骤 3）。
6a. **wind/**：`beaufort.json` = `[{ "speed_kmh", "expected" }]`，覆盖每级下限恰好相等、下限之下一点、0、负数、超 12 级；`compass.json` = `[{ "direction_deg", "expected" }]`，覆盖 8 个方位中心、`22.5` 等边界、`0` / `360` / 负数 / 超 360（§7.4.1）。`weather-json/` 的用例另带可选 `expected_split = { today: date | null, upcoming: [date…] }`，锁定 `split_days`；`expected.current` 中的 `date` / `apparent_temperature` / `wind_speed` / `wind_direction` 为新增字段（缺失期望值即 `null`）。
7. **pomodoro/**：`input` = `{ phase, phase_started_at, focus_secs, break_secs, now }`；`expected` = `PomodoroView`。须覆盖每个 phase、临界（`elapsed == duration`）、overtime、`Idle`。锁定 `pomodoro_view` 各端一致（§11.2）。
8. **pomodoro-transition/**：`input` = `{ state, event, now }`；`expected` = 迁移后的 `PomodoroState`。须覆盖 §11.3 的每条迁移规则 + `Tick` 触发 `*Ended` 的临界 + `*Ended` 超时很久（数小时）`Tick` 仍不变（无自动收工）。锁定 `pomodoro_reduce` 各端一致。
9. **ping-output/**：`input` = `{ "text": <ping 原始输出> }`；`expected` = `{ sent, rtts_ms }` 或 `{ "error": "Parse" }`。覆盖 macOS 与 Linux iputils 格式、部分丢包、全丢、`DUP!`、无统计行（§12.3）。**Windows 端不适用**：Windows 用 `Ping` API 直接取 RTT、不解析文本（ADR-015），因此不实现 `parse_ping`、不跑本类向量。
10. **probe-stats/**：`input` = `{ sent, rtts_ms }`；`expected` = `ProbeStats`。覆盖奇/偶数中位数、`received` 0 / 1 / ≥2、取整边界、`sent == 0`（§12.3）。
11. **probe-group/**：`input` = `{ group, results }`；`expected` = `GroupSummary` 或 `null`。覆盖最佳目标选择、同值取先、全组丢失、空组（§12.4）。
12. **captive-portal/**：`input` = `{ status, body }`；`expected` = `CaptiveState`。覆盖决策表 3 行（§12.5）。
13. **network-health/**：`input` = `network_health` 的输入；`expected` = `HealthLevel`。覆盖决策表 7 行每一行、阈值恰好相等（不触发）、网关封 ICMP 被剔除（§12.4）。
14. **throughput/**：`input` = `{ bytes, elapsed_ms }`；`expected` = `{ "mbps": float | null }`（§12.6）。

向量格式示例（`repo-state/diverged.json`）：

```json
{
  "input": { "ahead": 2, "behind": 3, "staged": 0, "modified": 0,
             "untracked": 0, "conflicted": 0, "has_upstream": true, "error": null },
  "expected": "Diverged"
}
```

### 10.3 一致性流程

- 任何影响行为的规格变更，**必须同步新增/更新测试向量**（见 ADR-008 工作流）。
- 各端 CI 都加载 `docs/test-vectors/`（Windows 除 `ping-output/` 外）并断言 `parse(input) == expected` / `derive(input) == expected`。
- 向量是各端一致性的**客观闸门**：各端只要都过向量，即视为行为一致。

## 11. 番茄钟（Pomodoro）

> 依据 [ADR-012](architecture/adr-012-pomodoro-timer.md)。一个常驻桌面小工具：专注 / 休息计时，
> 时段结束时**闪烁托盘/菜单栏图标**做强提醒。移植自作者的网页版 `pomodoro-vue`。

### 11.1 分层

| 层 | 内容 | 性质 | 测试 |
|----|------|------|------|
| 纯逻辑 | `pomodoro_view`（状态 → 展示数据）、`pomodoro_reduce`（状态迁移） | 确定性纯函数 | **测试向量**（§10.2 的 `pomodoro/` 与 `pomodoro-transition/`）+ 各端单测 |
| UI 层 | 1 秒 tick 定时器、面板渲染、托盘图标状态机、系统通知、提示音、空闲提醒（§11.4 第 8 项）、再提醒（§11.4 第 9 项） | 有副作用、各端机制不同 | 无向量；各端对照本节可观察行为走查 |

数据模型见 §5.6。番茄钟状态是**内存中唯一的一份 `PomodoroState`**，不写盘，应用重启后回到 `Idle`（ADR-012：符合 ADR-001「无数据库」）。

### 11.2 `pomodoro_view(state, now)` 派生规则

设 `elapsed_raw = now - phase_started_at`（`Focus` / `FocusEnded` 用 `focus_secs`，`Break` / `BreakEnded` 用 `break_secs`）：

| phase | remaining_secs | elapsed_secs | overtime_secs | progress | alerting |
|-------|:--------------:|:------------:|:-------------:|:--------:|:--------:|
| `Idle` | 0 | 0 | 0 | 0.0 | false |
| `Focus` | `max(0, focus_secs - elapsed_raw)` | `elapsed_raw` | 0 | `clamp(elapsed_raw / focus_secs, 0.0, 1.0)` | false |
| `Break` | `max(0, break_secs - elapsed_raw)` | `elapsed_raw` | 0 | `clamp(elapsed_raw / break_secs, 0.0, 1.0)` | false |
| `FocusEnded` | 0 | `focus_secs` | `max(0, elapsed_raw - focus_secs)` | 1.0 | true |
| `BreakEnded` | 0 | `break_secs` | `max(0, elapsed_raw - break_secs)` | 1.0 | true |

- `phase_started_at` 为空时（只可能在 `Idle`）所有数值字段取 0。
- `elapsed_raw = now - phase_started_at`，可能为负（`now` 早于开始时刻，正常不会发生）——`remaining` 的 `max` 与 `progress` 的 `clamp` 已兜住，`elapsed_secs` 直接透传。
- `progress` 是浮点：分子分母都是整数秒，先转浮点再相除（`elapsed_raw as f64 / focus_secs as f64`），各端结果按 IEEE-754 double 必须逐位一致。
- 显示层把 `remaining_secs` / `overtime_secs` 格式化为 `mm:ss`；派生层只给整数秒。

### 11.3 `pomodoro_reduce(state, event, now)` 迁移规则（按序匹配，命中即止）

`PomodoroEvent ∈ { StartFocus, StartBreak, Stop, Tick }`


| 序 | 条件 | 结果 state |
|----|------|-----------|
| 1 | `event == StartFocus` | `{ phase: Focus, phase_started_at: now, focus_secs, break_secs }`（`focus_secs`/`break_secs` 沿用 state 现值，见下方说明）|
| 2 | `event == StartBreak` | `{ phase: Break, phase_started_at: now, focus_secs, break_secs }` |
| 3 | `event == Stop` | `{ phase: Idle, phase_started_at: null, focus_secs, break_secs }` |
| 4 | `event == Tick` 且 `phase == Focus` 且 `now - phase_started_at >= focus_secs` | `phase → FocusEnded`（其余字段不变）|
| 5 | `event == Tick` 且 `phase == Break` 且 `now - phase_started_at >= break_secs` | `phase → BreakEnded`（其余字段不变）|
| 6 | 其余（含 `Tick` 在 `Idle` / `*Ended`（无论超时多久）/ `Focus`/`Break` 未到时）| state 不变 |

- **时长冻结**：`reduce` 只读 `state.focus_secs` / `state.break_secs`，从不读配置——一旦进入一个时段，它的目标时长就定死在 state 里，中途改配置不影响正在跑的（含 `*Ended`）时段。配置的时长变更由 **UI 层**注入：仅当 `phase == Idle` 时，把最新配置的 `focus_minutes*60` / `break_minutes*60` 写回 `state`；非 `Idle` 时不写，等下次回到 `Idle` 再生效（见 §11.4 步骤 7）。
- **无自动收工**：`*Ended` 是终态，只由用户显式 `StartFocus` / `StartBreak` / `Stop` 退出——不自动切到下一段，也**不会因超时太久自动回 `Idle`**（ADR-012 修订 2026-10-13：早先的"30 分钟自动收工"让番茄钟悄悄进入静默，用户容易忘了开；现在任何非计时状态都持续提醒，见 §11.4 步骤 8）。
- "确认"没有独立事件：用户点面板任一按钮即产生对应的 `Start*` / `Stop`，UI 据此停止提醒（§11.4 步骤 5）。

### 11.4 UI 层职责（各端各自实现，不进向量）

1. **1 秒 tick**：Slint `Timer` / SwiftUI `Timer` / WinUI `DispatcherQueueTimer` 每秒 `state = pomodoro_reduce(state, Tick, now)`，再 `pomodoro_view` 重渲染。与时钟每秒刷新（ADR-006）同类，独立于快照采集。
2. **面板**（§9 置顶「当下」卡片的番茄钟子区域，见 ADR-013）：phase 标签、剩余 `mm:ss`（`*Ended` 显示 `+mm:ss`）、**环形进度环**（进度取 `pomodoro_view.progress`，`mm:ss` / `+mm:ss` 居中，环色随 phase，`*Ended` 整环填满并变色）、主切换按钮 + `Stop`（主按钮文案/事件随 phase 走，见 §9 第 1 项；`*Ended` 时点主按钮即"确认"并进入下一段，点 `Stop` 即"确认"并回 `Idle`）。`*Ended` 高亮边框、空闲提醒的琥珀提示只包住这个子区域，不波及同卡右半的时钟。环形进度环是纯展示、无逻辑、不进向量（同 ADR-006 时钟由各端 UI 自绘）。macOS 已按此实现，Windows 照此实现；Linux（Slint 主窗口 + plasmoid）待跟进，跟进前可用横向进度条 + 独立分区。
3. **托盘 / 菜单栏图标状态机**（由 `phase` / `alerting` 驱动）：

   | phase | 图标 |
   |-------|------|
   | `Idle` | 中性图标（Linux：暗灰圆点；macOS：保留现有 `square.grid.2x2`；Windows：应用图标），菜单仍可开始 |
   | `Focus` / `Break` | 常态图标（Linux：绿/蓝圆点；macOS：`timer` 模板符号；Windows：计时器图标，跟随任务栏深 / 浅色），tooltip 显示阶段 |
   | `FocusEnded` | **闪烁**：UI 定时器 ~1.5 Hz 在「红色」与「暗/透明」间切换图标 |
   | `BreakEnded` | **闪烁**：同上，用「橙色」 |

   `Idle` 且空闲提醒生效时（见下方第 8 项，缺省即生效）图标改为**琥珀色闪烁**；其余四个 phase 的图标不受空闲提醒影响。

   - Linux：StatusNotifierItem，`ksni` crate（独立 D-Bus 线程），提供右键菜单项（开始专注 / 开始休息 / 停止）触发对应事件。图标为代码生成的 ARGB32 色块（v1；后续可换成 ADR-012 的番茄剪影 PNG）。
   - macOS：切换 `NSStatusItem.button.image`。`Focus` / `Break` 用 `timer` SF Symbol + 北京时间的 template 图。`*Ended` 用**实心胶囊**（2026-11-30 修订，见 ADR-012）：
     - **亮帧**：圆角胶囊（圆角 = 高度 / 2）填红（`FocusEnded`，`systemRed`）/ 橙（`BreakEnded`，`systemOrange`），里面是**白色、半粗体**的 `bell.fill` SF Symbol + 北京时间 `HH:mm`。
     - **暗帧**：同一 `bell.fill` + 时间，template 渲染（跟随菜单栏明暗），**无底色**。
     - 亮 / 暗两帧**画在同一尺寸里**（暗帧也留出胶囊的内边距），闪烁时菜单栏其他项不左右跳动。
     - **节奏不对称**：亮 0.9 s、暗 0.4 s——以"亮着"为主，偶尔熄一下。
     - 系统开启「减弱动态效果」（`NSWorkspace.shared.accessibilityDisplayShouldReduceMotion`）时**不闪**：`*Ended` 常亮胶囊，空闲提醒常亮琥珀。
     - 空闲提醒（步骤 8）保持原样：`timer` + 时间整张图着琥珀色，亮帧不透明 / 暗帧 25% 不透明度，各 0.65 s，**不画胶囊**——比 `*Ended` 弱一档。
     - 进入 `*Ended` 叠加 `NSApp.requestUserAttention(.criticalRequest)` 让 Dock 图标跳动（用户激活本应用后系统自动停跳；每轮再提醒重新发起，见步骤 9），并设 **Dock 角标** `NSApp.dockTile.badgeLabel = "+<分钟>"`（分钟 = `overtime_secs / 60` 向下取整，每个 tick 刷新；不会因激活应用而消失）。确认时 `cancelUserAttentionRequest` 并清空角标。
   - Windows：`H.NotifyIcon.WinUI`（`Shell_NotifyIcon`）。图标为预制 `.ico`（含 16 / 20 / 24 / 32 px，适配不同 DPI）：应用图标、计时器图标（深 / 浅两套）、红 / 橙 / 琥珀三色亮帧与对应暗帧；闪烁 = UI 定时器切换图标。进入 `*Ended` 时若主窗口当前有任务栏按钮（可见或最小化），叠加 `FlashWindowEx(FLASHW_ALL | FLASHW_TIMERNOFG)` 让任务栏按钮闪烁（对应 macOS Dock 跳动）；窗口已隐藏到托盘时只闪托盘。确认时 `FlashWindowEx(FLASHW_STOP)`。右键菜单与 tooltip 见 §9.1。
   - 番茄剪影图标资产（未来）：`app-linux/ui/icons/tray/`、`app-macos/Resources/`、`app-windows/src/WDashboard.App/Assets/Tray/`（设计见 ADR-012「图标设计」）。
4. **进入 `*Ended` 的那一刻（每次只触发一次，用 phase 边沿判断，不在每个 tick 重复）**：
   - `notify == true` → 一条系统通知。macOS `osascript -e 'display notification …'` 子进程（不需打包/授权，也延续 ADR-003 "shell out"）；Linux `notify-send` 子进程；Windows App SDK `AppNotificationManager`（不打包模式，启动时 `Register()` 一次）。标题 `w_dashboard`；正文：专注结束 `Focus session done — time to get up and move.` / 休息结束 `Break's over — ready to focus?`（与 macOS / Linux 现有文案一致）。
   - `sound == true` → 播一次提示音（进入 `FocusEnded` 与 `BreakEnded` 都响；2026-11-30 修订，早先 `BreakEnded` 不响）。macOS `NSSound(named: "Glass")`；Linux `canberra-gtk-play -i complete` 或 `paplay …/complete.oga` 子进程；Windows `PlaySound` 播系统声音别名 `SystemNotification`（异步）。两种结束仍靠颜色区分：`FocusEnded` 红、`BreakEnded` 橙。
   - 子进程 / 通知失败 **静默降级**（延续 SDD §2、AGENTS.md：单项失败不拖垮整体）。
5. **确认**（用户点任意 `Start …` / `Stop`）：停止图标闪烁定时器、复位图标、取消 `requestUserAttention` 并清空 Dock 角标（macOS）/ `FlashWindowEx(FLASHW_STOP)`（Windows）、复位再提醒计数（步骤 9）。
6. **无 SNI host 兜底（Linux）**：启动时检测不到 `org.kde.StatusNotifierWatcher` 时，`*Ended` 态改为——面板内大号高亮横幅 + 窗口标题加前缀 `⏰`；其余行为不变。
7. **配置加载**：各端目前都**没有配置文件热重载**（`[pomodoro]` 只在启动时读一次；改了番茄钟设置需重启，重启本就回 `Idle`，与"状态不持久化"一致）。**若**将来加了热重载，按下述规则处理，且这几条都属 UI 层、不进向量：
   - `pomodoro.enabled` 由 `true` 变 `false`：立即对 state 施加 `Stop`（回 `Idle`）、隐藏该分区、注销托盘图标状态；由 `false` 变 `true`：显示分区、注册托盘、state 为 `Idle`。
   - `focus_minutes` / `break_minutes` 变化：仅当 `phase == Idle` 时把新值写回 `state.focus_secs` / `state.break_secs`；非 `Idle` 时不动，等回到 `Idle` 再写（配合 §11.3「时长冻结」——`state` 里冻结的那份才是权威）。
   - `notify` / `sound` / `remind_every_minutes` 变化：下一次进入 `*Ended` 或下一轮再提醒时按新值执行。
   - `idle_nudge` 变化：下一个 tick 起按新值重算判据（见步骤 8）。
8. **空闲提醒（idle nudge）**：只要番茄钟没有在计时（`Focus` / `Break`），图标就一直闪，提醒用户保持节奏——`*Ended` 闪红 / 橙（步骤 3），`Idle` 闪琥珀。番茄钟**没有"静默"的状态**（ADR-012 修订 2026-10-13，取代早先"每天早上开第一个专注前才闪"的早晨提醒）。**纯 UI 层**，不进 `PomodoroState`、不进向量。
   - **判据**（每 1 秒 tick 重算一次）：`pomodoro.enabled` 且 `pomodoro.idle_nudge` 且 `phase == Idle`。无时间窗口、不分工作日 / 周末、不看当天是否开过专注。应用启动即 `Idle`，所以启动后立即开始闪。
   - **提醒方式**：托盘 / 菜单栏图标以 `*Ended` 同频（~1.5 Hz）闪烁，颜色为**琥珀色**（`#F5A623`，与 `*Ended` 的红/橙区分开）；窗口标题（Linux）加 `⏰` 前缀。**不发系统通知、不响提示音**——比 `*Ended` 弱一档，只闪图标。macOS 不叠加 Dock 跳动，Windows 不闪任务栏按钮。
   - **`*Ended` 优先**：`*Ended` 时不是 `Idle`，判据自然不成立；红/橙闪烁照常。
   - **不影响系统休眠**：闪烁只靠普通 UI 定时器切图标，**不得**持有任何阻止休眠 / 息屏的电源断言（macOS `IOPMAssertion` / `ProcessInfo.beginActivity(.idleSystemSleepDisabled…)`、Windows `SetThreadExecutionState(ES_SYSTEM_REQUIRED|ES_DISPLAY_REQUIRED)`、Linux `org.freedesktop.ScreenSaver.Inhibit` / `systemd-inhibit` 等）。系统照常按自身策略锁屏、休眠；唤醒后下一个 tick 自然恢复（`Focus` / `Break` 期间睡过头则唤醒即进入 `*Ended` 闪烁）。

9. **再提醒（repeat reminder）**（2026-11-30 修订，见 ADR-012）：`*Ended` 等待确认期间，每超时满 `remind_every_minutes` 分钟再提醒一轮，直到用户确认。**纯 UI 层**，不进 `PomodoroState`、不进向量。
   - **轮次**：`interval = remind_every_minutes * 60`；`round = interval > 0 ? floor(pomodoro_view(state, now).overtime_secs / interval) : 0`。进入 `*Ended` 那一刻（步骤 4）记 `last_round = round`——那一次就算本轮提醒，不重复。之后每个 tick 若 `round > last_round` 则触发**一轮**再提醒并令 `last_round = round`（睡眠唤醒后一次跳过多轮也只提醒一次）。确认（步骤 5）后清零。
   - **一轮再提醒** = `notify == true` 时一条系统通知 + `sound == true` 时一次提示音（与步骤 4 同机制、同声音）+ macOS 重新 `requestUserAttention(.criticalRequest)`（若上一个请求还在则先取消再发；本应用处于前台时系统不跳，属预期）/ Windows 主窗口有任务栏按钮时再 `FlashWindowEx`。
   - **通知正文**（`M` = `overtime_secs / 60` 向下取整）：`FocusEnded` → `Focus ended M min ago — time to get up and move.`；`BreakEnded` → `Break ended M min ago — ready to focus?`。标题仍为 `w_dashboard`。
   - `remind_every_minutes == 0`：不做再提醒；图标闪烁、Dock 角标（macOS）照常。
   - 与图标闪烁相互独立：闪烁持续不断，再提醒是叠加在上面的间歇性加强。

### 11.5 番茄钟非目标（v1，见 ADR-012）

长休息（每 N 个专注后）、当日 / 历史统计、跨重启恢复、高频重复提示音（提示音只在进入 `*Ended` 与每轮再提醒时各响一次，不做每 N 秒 ding）、任务清单、多个并行计时器、番茄钟设置界面（改配置文件即可）。

## 12. 网络健康（Network Health）

> 依据 [ADR-014](architecture/adr-014-network-health.md)。展示**本机当前所连网络**的质量：延迟 / 丢包 / 抖动、
> Captive Portal、Wi-Fi 链路信息，以及手动测速。**测的是"实际路径"**——跟随系统默认路由与系统代理
> （开着 WireGuard / Clash 时即经隧道/代理后的真实体验）；唯一例外是 Captive Portal 检测（§12.5）。
> 落地状态：**macOS 先实现，Windows 随 M11 实现，Linux 待跟进**（规格与向量一次写全）。

### 12.1 分层

| 层 | 内容 | 性质 | 测试 |
|----|------|------|------|
| 纯逻辑 | `parse_ping`、`probe_stats`、`probe_group_summary`、`classify_captive`、`network_health`、`throughput_mbps` | 确定性纯函数 | **测试向量**（§10.2 第 9–14 类）+ 各端单测 |
| 采集 | 网关 ping 子进程、HTTP RTT / TCP 握手采样、Captive 请求、测速下载/上传 | 联网 / 子进程，有副作用 | 少量冒烟 |
| UI 层 | `Network`标签页、触发调度（定时 / 网络切换 / 手动）、链路信息（Wi-Fi / VPN / 代理） | 各端机制不同 | 无向量；对照本节走查 |

结果**只在内存**（最近一轮探测 + 最近一次测速），不写盘、不存历史，重启即空。

### 12.2 配置（`[network]` / `[[network_targets]]`，见 §4）

- `enabled = false`：不显示`Network`标签、不跑任何探测。
- `probe_interval_secs`：轻量探测的自动间隔，缺省 `60`；`0` = 不定时（仍在启动、网络切换、手动时探测）。
- `probe_samples`：每个目标每轮采样次数，缺省 `10`，合法 1–50。
- `probe_timeout_ms`：单次采样超时，缺省 `2000`，合法 100–10000。
- `speedtest_max_secs` / `speedtest_max_mb`：测速每个方向的时间 / 流量上限，缺省 `8` / `25`，均须 > 0。
- 测速地址（缺省值见 §4）：`speedtest_domestic_download_url` / `speedtest_domestic_upload_url`（Apple `mensura`）、
  `speedtest_overseas_download_url` / `speedtest_overseas_upload_url`（Cloudflare）。
- `[[network_targets]]`：每个探测目标 `{ label, group, method, url | host+port }`：
  - `group ∈ { "domestic", "overseas", "home" }`；
  - `method = "http"`（缺省）→ 必填 `url`（http/https）；`method = "tcp"` → 必填 `host` 与 `port`（1–65535）。
  - **配置文件里一个 `[[network_targets]]` 都没有时**用内置缺省目标（§4 示例中的 5 个）；写了任意一个则完全以配置为准。
- 非法值（未知 `group` / `method`、缺 `url` / `host` / `port`、越界数值）→ 带字段定位的可读错误，按 §4 既有规则处理。

### 12.3 采样方法与统计口径

**网关（ICMP，子进程，延续 ADR-003）**：

1. 取**物理网络接口**的默认网关（不是 VPN 隧道的）：macOS `ipconfig getoption <iface> router`（`<iface>` = 当前 Wi-Fi 接口，无 Wi-Fi 时取主有线接口）；Linux `ip -4 route show default dev <iface>`；Windows 取处于 `Up` 状态的 Wi-Fi 适配器（无则取有线以太网适配器）的 `NetworkInterface.GetIPProperties().GatewayAddresses` 中第一个 IPv4 地址。取不到网关 → 网关结果为空（`error = "no gateway"`），不影响其余。
2. `ping -c <probe_samples> -i 0.2 <gw>`（macOS 加 `-t <总超时秒>`，Linux 加 `-w <总超时秒>`；总超时 = `ceil(probe_samples*0.2 + probe_timeout_ms/1000) + 1`）。
3. 输出交 `parse_ping` 解析，再交 `probe_stats`。

**Windows 的网关采样**（ADR-015，替代上面第 2–3 步）：`ping.exe` 的输出随系统语言本地化，不做文本解析。改用
`System.Net.NetworkInformation.Ping` 顺序发 `probe_samples` 次 ICMP Echo，相邻两次间隔 200 ms，单次超时 `probe_timeout_ms`；
`sent = probe_samples`，`rtts_ms` = 各次 `Status == Success` 的 `RoundtripTime`（按发送顺序），直接交 `probe_stats`。
`RoundtripTime` 是整数毫秒（小于 1 ms 为 0），精度低于另两端——已知平台差异，不做修正。

**远端目标 `method = "http"`（HTTP 往返时延）**：

1. 每个目标用独立会话，**遵循系统代理**（macOS `URLSessionConfiguration.ephemeral`；Linux 读 `HTTPS_PROXY` 等环境变量；Windows 每目标一个 `HttpClient`，用 `HttpClient.DefaultProxy`——即当前用户的系统代理设置）、禁用缓存、保持连接复用。
2. 先发 1 次**预热请求**（不计入样本，用于建连 / TLS 握手）。预热失败 → 该目标 `sent = probe_samples`、全部视为丢失，`error` = 失败原因一行。
3. 再**顺序**发 `probe_samples` 次 `GET <url>`（头 `Cache-Control: no-cache`）。每个样本 = **请求发出 → 收到响应头**的耗时（macOS `URLSessionTaskMetrics.responseStartDate - requestStartDate`；Windows 用 `HttpCompletionOption.ResponseHeadersRead` 发请求，`Stopwatch` 从调用发送到返回响应头），单位 ms（浮点）。
4. **任何 HTTP 状态码**（含 404）都算成功——只要收到响应头；超时（`probe_timeout_ms`）/ 连接错误 / TLS 错误 = 丢失。响应体读完即丢弃。
5. 若服务器不支持 keep-alive，样本会含握手时间——已知偏差，不做修正。

**远端目标 `method = "tcp"`（TCP 握手）**：先解析域名（不计时），再顺序 `probe_samples` 次建立 TCP 连接，样本 = 连接建立耗时（ms），建立后立即关闭；超时 / 拒绝 = 丢失。

**`parse_ping(text) -> { sent, rtts_ms[] }`**（纯函数，`ping-output/` 向量，兼容 macOS 与 Linux iputils 输出）：

- `sent`：匹配 `(\d+) packets transmitted` 的整数。找不到 → `Parse` 错误。
- `rtts_ms`：按出现顺序，取每一行同时含 `icmp_seq=` 与 `time=<数>`（数可带小数）的那个数；**含 `DUP!` 的行忽略**；`Request timeout` 等行自然不匹配。

**`probe_stats(sent, rtts_ms[]) -> ProbeStats`**（纯函数，`probe-stats/` 向量）：

记 `r1(x) = round_half_away_from_zero(x * 10) / 10`（各端用 IEEE-754 double，Swift `.rounded()` / Rust `f64::round` 均为远离零取整；**C# 必须写 `Math.Round(x * 10, MidpointRounding.AwayFromZero) / 10`**——`Math.Round` 缺省是银行家舍入，会与另两端分叉）。
所有统计先用**未取整**的值算，最后各自 `r1` 一次。`received = len(rtts_ms)`。

| 字段 | 规则 |
|------|------|
| `sent` / `received` | 透传 / 计数 |
| `loss_pct` | `sent > 0`：`r1(max(0, sent - received) * 100.0 / sent)`；`sent == 0`：`100.0` |
| `rtt_min_ms` / `rtt_max_ms` | `received > 0` 时取最小 / 最大值的 `r1`；否则 `null` |
| `rtt_median_ms` | `received > 0`：升序排序后取中位数（偶数个取中间两数之和 / 2）再 `r1`；否则 `null` |
| `jitter_ms` | `received >= 2`：按**原始到达顺序**，`Σ|rtts[i] - rtts[i-1]|`（i 从 1，自左向右累加）`/ (received - 1)` 再 `r1`；否则 `null` |

> 抖动采用"相邻样本差的绝对值均值"（RFC 3550 思路的简化，不做指数平滑），各端必须逐位一致。

### 12.4 分组汇总与健康等级

**`probe_group_summary(group, results[]) -> GroupSummary?`**（纯函数，`probe-group/` 向量）。`results` = 该组各目标的 `{ label, stats }`（按配置顺序）。远端目标的 `stats` **总是非空**——预热失败也记为 `sent = probe_samples, received = 0`（§12.3）：

- 组内没有目标 → 返回 `null`。
- `sent = Σ stats.sent`，`received = Σ stats.received`，`loss_pct` 按 §12.3 同一公式。
- **最佳目标** = `received > 0` 中 `rtt_median_ms` 最小者（相等取配置顺序靠前者）；`best_label` / `median_ms` / `jitter_ms` 取自它。无最佳目标 → 三者 `null`。

> 用"最佳目标"的延迟代表一组：一组里某个远端服务器慢，不应把整个网络判差；丢包则全组累计。

**`network_health(input) -> HealthLevel`**（纯函数，`network-health/` 向量，决策表**按序匹配，命中即止**）。
`input = { path_available: bool, captive: CaptiveState, gateway: ProbeStats?, domestic: GroupSummary?, overseas: GroupSummary? }`。

先算参考指标（规则 5–7 用）：
- `gw_ok = gateway != null && gateway.received > 0`（网关封 ICMP 时整体剔除，不算丢包）
- `loss = max(domestic.loss_pct, gw_ok ? gateway.loss_pct : 0)`
- `jitter = max(domestic.jitter_ms ?? 0, gw_ok ? (gateway.jitter_ms ?? 0) : 0)`
- `latency = domestic.median_ms`

| 序 | 条件 | HealthLevel |
|----|------|-------------|
| 1 | `!path_available` | `Offline` |
| 2 | `captive == Detected` | `CaptivePortal` |
| 3 | `domestic`、`overseas` 至少一个非空，且**每个非空的**都 `received == 0` | `NoInternet` |
| 4 | `domestic == null` 或 `domestic.median_ms == null` | `Unknown` |
| 5 | `loss > 5.0` 或 `jitter > 50.0` 或 `latency > 150.0` | `Poor` |
| 6 | `loss > 1.0` 或 `jitter > 20.0` 或 `latency > 60.0` | `Fair` |
| 7 | 其余 | `Good` |

- 国外组与「家」组**不参与**等级判定（跨境延迟天然高，不代表热点差），只展示。
- 阈值常量：`POOR_LOSS=5.0`、`POOR_JITTER=50.0`、`POOR_LATENCY=150.0`、`FAIR_LOSS=1.0`、`FAIR_JITTER=20.0`、`FAIR_LATENCY=60.0`（单位 % / ms）。比较均为严格大于。
- 采样 10 次时丢 1 个即 10% > 5% → `Poor`，这是刻意的：公共 Wi-Fi 上 10% 丢包已明显影响体验。

### 12.5 Captive Portal 检测

- 请求 `http://captive.apple.com/hotspot-detect.html`：**绑定物理接口、不走代理**（§12 开头的唯一例外——未认证热点上隧道建不起来），**不跟随重定向**，超时 5 秒。
  - 必须**显式指定**物理网卡（macOS：`NWPathMonitor(requiredInterfaceType: .wifi)` 取到的 `NWInterface`，无 Wi-Fi 时取有线），再设为连接的 `requiredInterface`。仅"禁止隧道接口类型"不够：全局 VPN 下系统默认路径只提供 `utun*`，连接会直接报 Network is down。
  - Windows：`HttpClient` 设 `UseProxy = false`、`AllowAutoRedirect = false`；`SocketsHttpHandler.ConnectCallback` 里对 socket 设 `IP_UNICAST_IF`（值为物理网卡的 IPv4 接口索引，网络字节序），强制从 Wi-Fi（无则有线）网卡发出，不走 WireGuard / Clash TUN 等隧道适配器。目标地址与另两端相同（`captive.apple.com`），`classify_captive` 与向量不变。
    已知限制：WireGuard for Windows 全局隧道开启 kill-switch（"Block untunneled traffic"）时，系统防火墙会拒绝一切不走隧道的连接，绑定物理网卡的请求在 `connect` 时被拒（`WSAEACCES`），Captive 结果为 `Unknown`；同理网关 ICMP 全部丢失，按 §12.4 `gw_ok = false` 被剔除，不影响健康等级。
- **`classify_captive(status, body) -> CaptiveState`**（纯函数，`captive-portal/` 向量）：

| 序 | 条件 | 结果 |
|----|------|------|
| 1 | `status == 200` 且 `body` 含 `Success` | `NotDetected` |
| 2 | `200 <= status <= 399` | `Detected`（被门户页替换或重定向） |
| 3 | 其余 | `Unknown` |

- 请求本身失败（超时 / 连接错误）→ 采集层直接给 `Unknown`（不经此函数）。

### 12.6 测速（手动）

- **只由按钮触发**；进行中按钮禁用、显示当前步骤；**期间暂停轻量探测**（定时 / 网络切换触发顺延到测速结束后跑一轮）。
- 顺序执行 4 步：国内下行 → 国内上行 → 国外下行 → 国外上行。每步独立，失败只记该步 `error`，继续下一步。
- 走系统代理（实际路径），禁用缓存。
- **下行**：`GET <download_url>`，流式读取并计数；从**收到第一个响应体字节**开始计时；已读 ≥ `speedtest_max_mb × 1_000_000` 字节或计时达 `speedtest_max_secs` 即取消；`elapsed_ms` = 首字节 → 停止。非 2xx → `error`。
- **上行**：`POST <upload_url>`，请求体为 `speedtest_max_mb × 1_000_000` 字节**伪随机**数据（避免被代理压缩）；从请求开始计时，计时达上限即取消；`bytes` = 已发送字节数（进度回调），`elapsed_ms` = 开始 → 完成或取消。
- 速率由 **`throughput_mbps(bytes, elapsed_ms) -> float?`**（纯函数，`throughput/` 向量）算：`bytes <= 0` 或 `elapsed_ms <= 0` → `null`；否则 `r1(bytes * 8.0 / (elapsed_ms * 1000.0))`（Mbps，1 Mb = 10⁶ bit）。
- 单流测速，跨境高延迟路径可能低估——已知取舍（ADR-014）。

### 12.7 链路信息（UI 层采集，不进向量）

- **路径**：macOS `NWPathMonitor`——`path_available = (status == .satisfied)`；接口类型（Wi-Fi / 有线 / 其他）；**经 VPN** = 默认路径走 `utun*` / `ipsec*` / `ppp*` 接口；**系统代理** = `CFNetworkCopySystemProxySettings` 中 HTTP 或 HTTPS 代理已启用。Linux 待跟进（`ip route`、`nmcli`）。
  - Windows：`path_available` = 存在 `Up` 状态、非环回、有 IPv4 默认网关的适配器；**默认路由接口** = 去往公网地址（如 `1.1.1.1`）时系统选中的接口（`GetBestInterfaceEx`）；接口类型取其 `NetworkInterfaceType`（`Wireless80211` → Wi-Fi，`Ethernet` → 有线，其余 → 其他）；**经 VPN** = 默认路由接口类型为 `Ppp` / `Tunnel`，或适配器描述含 `WireGuard` / `Wintun` / `TAP`；**系统代理** = 当前用户 WinINET 设置（`WinHttpGetIEProxyConfigForCurrentUser`）里启用了手动代理或 PAC 脚本。
- **Wi-Fi**（macOS CoreWLAN `CWWiFiClient.shared().interface()`）：SSID、RSSI（dBm）、噪声（dBm）、信噪比（= RSSI − 噪声）、协商速率（Mbps）、信道与频段（2.4 / 5 / 6 GHz）。
  - 读 SSID 需**定位权限**：`.app` 的 `Info.plist` 声明 `NSLocationUsageDescription` / `NSLocationWhenInUseUsageDescription`，首次进入`Network`标签时用 `CLLocationManager` 申请。未授权 / 开发态 `swift run` → SSID 显示 `(needs Location permission)`，其余字段照常。
  - 当前不是 Wi-Fi → Wi-Fi 区显示 `Not connected via Wi-Fi`。
  - **Windows**（Native WLAN API `wlanapi.dll`）：`WlanQueryInterface(wlan_intf_opcode_current_connection)` 取 SSID 与协商速率（`ulRxRate` / `ulTxRate`，kbps → Mbps）；`wlan_intf_opcode_rssi` 取 RSSI（dBm）；信道 / 频段由 `WlanGetNetworkBssList` 中当前 BSSID 的中心频率换算。**WLAN API 不提供噪声**，噪声与信噪比显示 `—`。
    Windows 11 24H2 起读 SSID 需要用户在"设置 → 隐私和安全性 → 位置"里允许桌面应用访问位置；未授权时 WLAN 调用返回拒绝访问，SSID 显示 `(needs Location permission)`，拿不到的其余字段显示 `—`。应用不自行请求授权（是否弹系统提示由 Windows 决定），`Network`页在该提示旁给一个 `Open location settings` 链接（`ms-settings:privacy-location`），由用户去设置里打开。
- RSSI 文案（仅展示）：`≥ -60` `strong`、`-60 ~ -70` `fair`、`-70 ~ -80` `weak`、`< -80` `very weak`。

### 12.8 UI 层职责

1. **标签切换**：主窗口顶部分段控件 `[ Dashboard | Network ]`（§9）。`Dashboard`= 现有全部内容；`Network`= 本节页面。`network.enabled == false` 时不显示分段控件。
2. **轻量探测的触发**（一轮 = 网关 + 全部目标 + Captive，目标间可并发，同一目标内顺序采样）：
   - 启动时一轮；之后每 `probe_interval_secs` 一轮（`0` 则不定时）；
   - 网络切换（`NWPathMonitor` 路径变化，去抖 3 秒）后一轮。macOS 同时监视默认路径与仅 Wi-Fi 路径（全局 VPN 下换热点，默认路径仍只显示 `utun*`），两者都首次回报后才建立基线，避免启动时误触发。Windows 监听 `NetworkChange.NetworkAddressChanged` 与 `NetworkAvailabilityChanged`，同样去抖 3 秒；判据为"默认路由接口或物理网卡的网关 / SSID 与基线不同"，启动时先记录基线，避免误触发；
   - `Re-check`按钮手动一轮。
   - 一轮进行中再来触发 → **合并**：当前轮结束后若有挂起触发，再跑一轮（最多挂起一个）。测速进行中 → 顺延到测速结束。
   - 一轮结束后：按 §12.4 先算各组 `GroupSummary`，再算 `HealthLevel`，原子替换内存中的最近结果。
3. **页面结构**（从上到下）：
   - **概览**：健康等级徽标（大）+ 与等级一一对应的**固定**说明文案（如 `CaptivePortal` → `Connected to the hotspot, but you must sign in on its web page first`；UI 不自行分析是哪项指标超标——具体数字看延迟表）、路径行（`Wi-Fi "SSID" · via VPN (utun4) · system proxy on`；Windows 括号里是 VPN 适配器名，如 `via VPN (wg0)`）、最近探测时间、`Re-check`按钮（探测中转圈）。
   - **Wi-Fi**：§12.7 字段。
   - **延迟**：表格，按 网关 / 国内 / 国外 / 家 分组；组标题行显示 `GroupSummary`（中位延迟 / 抖动 / 丢包，取最佳目标）；目标行显示 label、方法（ICMP / HTTP / TCP）、中位延迟、抖动、丢包；失败行灰显 + hover 看 `error`。
   - **测速**：2×2 网格（国内 / 国外 × 下行 / 上行，Mbps）、`Run speed test`按钮、进行中步骤文案、最近测速时间、一行流量提示（`Uses about 50–100 MB per run`）。
4. **颜色语义与显示名**：`Good` 绿（`Good`）、`Fair` 黄（`Fair`）、`Poor` 红（`Poor`）、`NoInternet` 红（`No internet`）、`CaptivePortal` 橙（`Sign-in required`）、`Offline` 灰（`Offline`）、`Unknown` 灰（`Unknown`）。
5. **降级**：任一目标 / 网关 / Captive / 测速步骤失败，只影响它自己的格子（§2「单项失败不拖垮整体」）。

### 12.9 网络健康非目标（v1，见 ADR-014）

历史曲线 / 存盘、告警通知、菜单栏 / 托盘上的健康指示、到家测速（v2：HomeLab nginx / iperf3）、
"热点直连 vs 经隧道"双路径对比、负载下延迟（bufferbloat）、DNS 解析耗时、公网出口 IP / 运营商、多流并发测速、自动测速。

## 13. 构建与分发

- **app-linux**：独立的 Rust 工程，`cargo build`（`build.rs` 编译 `.slint` 文件为生成代码）；产物为可执行文件，配 `.desktop` 入口。测试 `cargo test`（含加载共享测试向量）。
- **app-macos**：独立的 Swift/Xcode 工程；产物为 `.app`。测试用 XCTest（含加载同一份共享测试向量）。安装与开机自启见 §9.2。
- **app-windows**：独立的 .NET 解决方案（`app-windows/WDashboard.sln`，ADR-015）：`WDashboard.Core`（`net10.0` 类库，无 UI 依赖）+ `WDashboard.App`（WinUI 可执行项目）+ `WDashboard.Core.Tests`（xUnit，加载同一份共享测试向量，`ping-output/` 除外）。构建 `dotnet build`，测试 `dotnet test`。发布为**不打包**（unpackaged）的自包含目录：`dotnet publish -c Release -r win-x64 --self-contained`，并设 `WindowsAppSDKSelfContained=true`，目标机无需另装 .NET 或 Windows App SDK 运行时。最低系统 Windows 11。安装与开机自启见 §9.2。
- 各端**无任何跨语言构建步骤**（无交叉编译、无 FFI 绑定生成、无 XCFramework）。
- 改动数据模型或派生规则时：先改 SDD 与测试向量，再让各端各自同步实现（见 ADR-008）。

## 14. 非目标（当前阶段明确不做）

- 不做后端/服务端、不做跨机汇总、不做 Web 端（见 ADR-001 的 Revisit Trigger）。
- git 写操作只做三个显式的安全同步操作：`pull --ff-only` / `push` / `fetch`（见 §7.5、ADR-011）。**不做** commit / 非 ff 的 merge / rebase / 冲突解决 / stash / `push --force` / 分支切换 / 任何交互式操作——面板不是 git 客户端。
- 不做历史趋势、告警、通知中心。
- 不做多用户、不做鉴权。
- 不抽取共享二进制 core、不引入 FFI（见 ADR-002）。
- 番茄钟只做久坐提醒这一个工具，不扩成效率套件：番茄钟自身非目标见 §11.5、ADR-012。
- 网络健康只看"此刻"：不存历史、不告警、不自动测速、不测到家速率（v1）；完整清单见 §12.9、ADR-014。

## 15. 未来演进预留

`DashboardSnapshot` 是可序列化结构。若未来需要演进到"Agent 上报 + 中心查看"（ADR-001 方案 B），
只需在各端采集层之外各加一层上报模块，将快照序列化后 push 到服务端，**UI 与采集逻辑无需改动**。

若未来需要 OpenWeatherMap 的差异化能力（如分钟级降水临近预报，见 ADR-005 Revisit Trigger），天气采集可演进为可插拔的多提供方设计：`[weather]` 增加可选 `provider`（默认 `open-meteo`）与 `api_key`（仅 `openweathermap` 时需要）字段，`WeatherReport` 模型不变，各 provider 各自实现"拉取 + 解析为 WeatherReport"。**当前阶段（v1）不做此抽象**，只实现 Open-Meteo 一种数据源。
