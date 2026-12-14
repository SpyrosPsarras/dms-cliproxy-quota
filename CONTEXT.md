# dms-cliproxy-quota

A DankMaterialShell taskbar plugin that shows provider quota and account health
from CLIProxyAPI, so quota is visible without opening pi or any other tool.

## Language

**Provider**:
A model vendor as CLIProxyAPI names it (`claude`, `codex`, `github-copilot`).
One carousel page per provider.
_Avoid_: subscription, service, vendor

**Account**:
One credential CLIProxyAPI holds for a provider. A provider may have several;
the proxy routes each request to whichever live account has headroom, preferring
higher `priority` values first (default `0`). Within a provider, accounts are
stably ranked by descending `priority`.
_Avoid_: auth file, subscription, user

**Account colour**:
Colour assigned by account list order and shared by the account line's colour
bar, chip swatch, and the day bars' account segments. Fixed hues that avoid the
health colours. It applies only to providers with at least two accounts
and only after per-account token data arrives.

**Live account**:
An account that is not `disabled`, not `unavailable`, is `supported`, has
`status` "active", and reports at least one group. Only live accounts feed the aggregate.

**Troubled account**:
An account that is not serving: `disabled`, `unavailable`, or — when
supported — in a non-active status. A provider whose accounts are all
troubled has a problem and gets a tab dot. An error string on a serving account is degraded telemetry —
information, never a warning.
_Avoid_: erroring account, broken account

**Group**:
One quota window an account reports (`five-hour`, `seven-day`, ...). Group ids
and labels are data from the server; the plugin never special-cases them.
_Avoid_: window, limit, bucket

**remainingFraction**:
Fraction of a group's quota still available, 0–1. It is REMAINING, never used;
inverting it is a silent error.
_Avoid_: usage, used, consumed

**Aggregate**:
A provider's headline number: the worst group of the live account that took the
newest request. If no live account reports a request time, the worst group
within the highest-priority live account tier.
The winning account has `headline: true`; the popout names it on the quota card and
lists the other accounts below.
_Avoid_: total, average

**Focused provider**:
The carousel page currently selected. It alone drives the pill's ring.
Persisted across restarts. A manual choice holds until the active provider
changes, then focus moves to the new active provider.
_Avoid_: current provider

**Active provider**:
The provider whose live account took the newest request, by `lastRequestAt`.
Persisted, so a change while the shell was off still moves the focus.

**Pill**:
The taskbar element: by default a ring for the focused provider's aggregate,
plus a warning glyph when every tracked provider has a problem. Can optionally
pin specific providers or quota metrics (`pinnedQuotas`: `*` for all providers,
`provider`, `provider/group`, or `provider/authIndex/group` — where the middle
segment is the account's `authIndex` — also toggled directly from the popout)
and/or display every quota group per displayed provider (`showAllGroups`),
capped at 8 rings in the bar with a `+N` overflow badge. A provider has a
problem when none of its accounts is serving; its tab carries a dot.

**Contract version**:
The response shape negotiated via the `X-Pi-Contract` request header and echoed
back. The plugin pins 2.
_Avoid_: schema, API version

**Payload schema**:
The `schemaVersion` field inside the response body. Moves independently of the
contract version; contract 2 currently ships payload schema 1.
_Avoid_: contract

**Untracked provider**:
A provider whose problem stays off the tab dot and the taskbar warning, by the user's
choice. Always still shown in the carousel — the widget silences alarms, never
hides data.
_Avoid_: muted, ignored, hidden

**Stale**:
Data the plugin cannot vouch for as current: the server marked it stale, or the
fetch failed. Stale numbers are dimmed and never presented as live.

**Instance**:
A named CLIProxyAPI configuration backed by a DMS plugin variant (`cliproxyQuota:<variantId>`).
Each instance has its own endpoint, key chain inputs, refresh interval, untracked providers,
and focus state, and appears as its own widget under Bar Settings → Add Widget.
_Avoid_: profile, account, server slot
