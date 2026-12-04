# ADR-017: 显示时区——Dashboard 的时间与系统时区解耦

## Status

Accepted（2026-12-04；macOS 先落地，Linux / Windows 待跟进。修订 ADR-006 的"主时钟 = `[[clocks]]` 第一项"）

## Context

**问题**：作者的 Mac 系统时区设为 `America/Los_Angeles`，但看时间的习惯是北京时间。Dashboard 里除时钟外的时间（天气 `Updated`、仓库 `Last updated` / `last fetch`、网络探测时间）都按**系统时区**显示，于是同一屏上出现"北京 16:50"与"Updated 00:41"并排，后者像是八小时前的数据。菜单栏时间又写死为 `Asia/Shanghai`，三套口径并存。

**约束**：
- 系统时区归系统管，应用不应要求用户改系统设置。
- 时钟模块本来就是"有意看多个时区"的地方，不应被统一口径吞掉。
- 其他时区的用户也要能用（不能把北京时间写死）。

## Options Considered

| 方案 | Pros | Cons |
|------|------|------|
| A. 一律跟随系统时区 | 零配置 | 正是本问题的来源 |
| B. 一律写死北京时间 | 对作者最省事 | 其他时区用户无法使用 |
| C. **新增配置 `general.display_timezone`（缺省 `Asia/Shanghai`），除时钟模块的副时钟外，所有用户可见时间都按它显示** | 口径唯一、可配置、与系统解耦 | 多一个配置项；主时钟的选取规则要改 |

## Decision

**选择方案 C**（作者选择）。

- `[general] display_timezone`：IANA tz id，缺省 `Asia/Shanghai`；非法 tz → 配置错误（同 `[[clocks]]` 校验）。
- **它控制**：主时钟（大字号那个）的时区、菜单栏 / 托盘时间、农历换算所用的本地日期、副时钟"日差"的参照日、以及应用里**所有其他**展示给用户的时刻（天气更新时间、仓库刷新 / fetch 时间、网络探测时间等）。
- **它不控制**：时钟模块里的**副时钟**（各按自己的 `tz`）；天气预报里的**日期**（那是天气地点当地的日历日，不是时刻）。
- **主时钟的选取**：`[[clocks]]` 中第一个 `tz == display_timezone` 的条目（沿用其 `label` / `lunar`）；没有则由 tz id 合成一个（label 取最后一段、下划线换空格，如 `Shanghai`；`lunar = false`）。其余 `[[clocks]]` 条目按配置顺序作为副时钟。
- 顺带：天气的 `Updated` 改为**相对时间**（`9 min ago`），绝对时刻（按显示时区）放进 hover。

## Consequences

- **Positive**：一屏之内时间口径唯一；系统时区随便设；其他时区用户改一行配置即可。
- **Negative**：主时钟不再是"`[[clocks]]` 第一项"，旧配置若把非显示时区的时钟写在第一位，它会变成副时钟。
- **Mitigation**：缺省 `display_timezone` 与缺省时钟列表的 `Beijing` 一致，作者与缺省配置的观感不变；规则由 `docs/test-vectors/display-time/` 锁定。

## Revisit Trigger

- 有人需要"主时钟"与"其他时刻"用不同时区 → 再拆一个配置。
