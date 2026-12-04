# ADR-016: Repos 移入独立标签页，Dashboard 只留"此刻"信息

## Status

Accepted（2026-12-04；macOS 先落地，Linux / Windows 待跟进。修订 ADR-014 的标签集合与 ADR-013 之后的 Dashboard 分区，不改变 ADR-001 / ADR-002 / ADR-008）

## Context

**问题**：Dashboard 从上到下是 Now（番茄钟 + 时钟）、Repos、chezmoi、Weather。Repos 列表最长，占了窗口中间一大块，把天气挤到底部。
作者近期固定在一台 MacBook 上工作，仓库很少落后或分叉，**几乎不再盯仓库状态**；而番茄钟、时间、天气是每天反复看的。

**约束**：
- 仓库同步状态仍要能一眼查到，并且出了需要处理的情况（Needs Pull 等）不能被"藏起来"而漏掉。
- 不引入新的通知机制（无后端、无历史，ADR-001）。

## Options Considered

| 方案 | Pros | Cons |
|------|------|------|
| A. Repos 保持在 Dashboard，默认折叠 | 改动小 | 折叠头仍占位；折叠态下看不到状态 |
| B. **Repos（+ chezmoi）移入顶部标签页 `[ Dashboard \| Network \| Repos ]`，标签文案带需关注计数** | Dashboard 只剩"此刻"信息，天气上移；计数保证不漏 | 看仓库要多点一下 |
| C. 放进菜单栏菜单 | 不占窗口 | 菜单栏是番茄钟的地盘（ADR-012），信息密度不够 |

## Decision

**选择方案 B**（作者选择）。

- 分段控件改为 `[ Dashboard | Network | Repos ]`（`network.enabled == false` 时为 `[ Dashboard | Repos ]`），按作者要求 `Repos` 放在 `Network` 之后。
- `Repos` 页 = 原 Repos 分区 + chezmoi 分区；`Dashboard` = Now + Weather。
- `Repos` 段带**需关注计数** `Repos (n)`：计 `Dirty` / `NeedsPush` / `NeedsPull` / `Diverged` / `Error`，不计 `Clean` / `NoUpstream`，也不计首次采集尚无结果的占位行。
- 仓库照常后台刷新（§8），与当前标签页无关。
- 顺带去掉窗口内的大号应用名标题（与窗口标题重复）。

## Consequences

- **Positive**：Dashboard 更矮、更聚焦；天气上移到 Now 之下。
- **Negative**：查看仓库细节多一次点击。
- **Mitigation**：标签上的计数在不切页时也提示"有仓库要处理"。

## Revisit Trigger

- 重新在多台机器间频繁切换工作、仓库状态又成了每天必看 → 考虑把 Repos 摘要（只列需关注的行）放回 Dashboard。
