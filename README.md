# CLIProxyAPI Quota

A [DankMaterialShell](https://github.com/AvengeMedia/DankMaterialShell) taskbar
plugin that shows how much provider quota remains behind your
[CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) server — every
provider, every quota group, without opening another tool.

<img width="390" alt="Popout with two accounts: quota rows, one-line accounts, and day bars stacked by account" src="docs/images/popout.png" /> <img width="390" alt="Day hover: that day's tokens per account with each account's models" src="docs/images/hover.png" />



## Requirements

**Your CLIProxyAPI server must run the
[pi-bridge](https://github.com/abix5/pi-cliproxyapi-bridge) plugin.** This is
not optional: stock CLIProxyAPI has no endpoint that reports remaining quota
or reset times, and everything its management API does offer requires the
full-admin management key. The bridge turns provider quota into a resource
route readable with an ordinary API key, cached server-side for 120 s so the
widget can never contribute to a provider rate limit. Without the bridge the
widget says "server has no quota plugin (pi-bridge)" and stops there.

On the desktop: DankMaterialShell 2.0.0 or newer, `curl`, `jq`. Optional: `secret-tool`
(libsecret) for reading the API key from KeePassXC or any other
freedesktop Secret Service vault.

## What you get

- **Taskbar pill** — the focused provider's logo and a ring filled with what
  *remains* of its quota, with the number beside it (under it on a vertical bar):
  the worst group of the live account that took the newest request — or, before
  any account reports a request time, the worst live account in the
  highest-priority tier (a cold-start heuristic; actual proxy routing also
  depends on cooldowns and model registrations) — so the ring tracks the
  account the proxy is using now. The pill follows the
  provider that took the newest request. Picking a provider by hand holds
  until requests move to another provider. A provider whose accounts are all
  not serving — disabled, unavailable, or (when supported) in a non-active
  state — gets a red dot on its tab. The pill shows a warning glyph only when
  every tracked provider has that dot. An error string on an account that is
  otherwise serving traffic (an unreadable quota meter upstream, say) is
  degraded telemetry: shown in the account detail, never a warning. The pill
  dims and adds `?` the moment the data stops being live: old numbers are
  never dressed up as current. Error text stays in the popout, never on the
  bar.
- **Popout** — a status line (loading, refreshing, updated, stale, or the
  fetch error) and a refresh button, then one
  tab per provider with its icon and remaining percentage (the selected tab
  adds the provider's name), wrapping to a second row when they do not fit;
  click a tab or press ←/→, or hover (or right-click) a tab to pin/unpin that
  whole provider on the taskbar. Clicking a provider icon or quota ring in the
  taskbar pill opens the popout straight to that provider (and expands the
  pinned account if it came from Other accounts).
  Each provider page reads top to bottom:
  - **Quota card** — titled with the account these numbers come from and
    its last request, with the provider's taskbar-warnings bell; one
    row per quota group with its reset countdown and a bar (click any row to
    pin or unpin that metric on the taskbar); then the account's
    ok/failed counters and any error. The group that sets the taskbar number
    is in bold. A pace warning appears only when a group is being used faster
    than its window.
  - **Other accounts** — one line per remaining account, ranked by
    CLIProxyAPI `priority` (higher first, server order on ties): colour dot,
    name, state tags and its lowest remaining percentage. Click to see
    priority (when non-zero), last request, ok/failed counters, any error and
    per-group bars (click any row to pin that account's group to the taskbar).
    Accounts with an error open by
    default; what you open or close stays that way across refreshes.
    Disabled accounts are listed and labelled, never silently dropped; an
    account whose provider reports no quota says "no quota reported" instead
    of pretending 0%.
  - **Usage** — today's and the week's tokens and requests ("7 days · 6
    recorded" when some days have no history), tokens per day for the last
    seven calendar days with the top of the scale and a dash for a day
    without history, and tokens per model. Tabs, days and model rows work
    from the keyboard too.

  When a fetch fails, the last good numbers stay on screen with muted colours,
  and the status line gives the error and their age.
- **Tokens per day and per model.** When the bridge reports per-model token
  counters (pi-bridge 0.10.0 or newer, contract v2 `models` field) each
  provider page charts tokens per day, stacked by model, and lists tokens per
  model; without them it charts requests per day. Counters are cumulative on
  the server and vanish when it restarts; the plugin snapshots them on every
  poll, diffs successive snapshots, and sums the deltas per local day. When a
  counter drops between two polls the plugin reads it as a restart and counts
  the new value as traffic since the restart, so a restart costs at most one
  poll interval of history instead of the whole day. Models are data:
  whatever the bridge reports renders, nothing is named in code.
- **Usage per account.** With two or more accounts on a provider, each
  account gets a colour: the day bars stack by account instead of by model,
  and account chips filter the usage section to one account. Hovering a day
  lists that day's tokens per account with each account's models. Requires
  pi-bridge 0.12.0 or newer; usage the bridge did not attribute to an account
  shows as grey "unattributed", with a key under the chart.
- **Providers are data, not code.** Group ids, labels, and providers come
  from the bridge and are never used in rendering or aggregation decisions;
  the one exception is picking an icon, and an unknown provider gets a
  generic one. A provider that ships a new quota group tomorrow renders
  today, and a static test bans provider, group, and model names from the
  source outside that icon map.

## Installation

```sh
git clone https://github.com/SpyrosPsarras/dms-cliproxy-quota \
  ~/.config/DankMaterialShell/plugins/cliproxyQuota
```

Then enable **CLIProxyAPI Quota** in DMS Settings → Plugins.

## Configuration

Out of the box the widget needs nothing on a machine that already runs
[pi](https://github.com/badlogic/pi-mono) with the `pi-cliproxyapi` extension:
endpoint and API key are read from pi's config on every fetch.

The API key is resolved through a three-source chain, first hit wins. Keys
from the first two sources live only in the process's memory — the widget
never writes a resolved key anywhere:

1. **Secret Service vault** — a lookup command, default
   `secret-tool lookup Title "cliproxyapi api key"`. Create a KeePassXC entry
   with that title and you are done; any `secret-tool` invocation works if
   you name things differently.
2. **pi's config** — `proxy.apiKey` from
   `~/.pi/agent/pi-cliproxyapi/config.json`, understanding pi's `!command`
   and `$ENV` forms.
3. **A literal key in the widget settings** — the last resort, and the one
   source that does sit on disk: DMS stores plugin settings as plaintext
   JSON, readable by anything that can read that file, and this key spends
   real quota. Prefer the vault.

Settings: vault lookup command, endpoint override (any form works — a pasted
`/v1` base is stripped to its origin), literal key, untracked providers,
refresh interval, **Pinned Quotas** (comma-separated `provider`,
`provider/group`, or `provider/authIndex/group` specs — where the middle
segment is the account's `authIndex` — to pin in the taskbar pill, `*` for all
providers, or empty to follow the focused provider; also toggled directly from
provider tabs — hover, right-click, or press `P` — and quota rows in the
popout), and **Show all quota groups in bar** (show a ring and percentage for
every quota group of each displayed provider instead of only its lowest group,
capped at 8 rings plus a `+N` badge). The endpoint override
matters when the widget should watch a different proxy than pi uses, or when pi
is not installed at all.

### Multiple instances

To watch more than one CLIProxyAPI server at the same time, add named
**Instances** in the plugin settings. Each instance has its own endpoint,
vault command or literal key, untracked providers, refresh interval, and
optional bar label, and appears as a separate widget under **Bar Settings →
Add Widget**. Named instances do not inherit pi's config or the default vault
command, so a second server never receives the default proxy's credentials.
Once any named instance is added, DMS's **Bar Settings → Add Widget** lists
only the named instances (`CLIProxyAPI Quota - <name>`); any existing default
widget keeps working, and deleting all named instances restores the bare widget
entry. Removing an instance stops any widget still referencing it from polling.
Cache and usage history stay isolated per server origin.

## How it works

One shell script, `get-quota`, owns everything that can fail: the key chain,
endpoint normalization, HTTP against the bridge's usage route (contract
version 2 pinned via `X-Pi-Contract`), staleness, and aggregation. It prints
one flat JSON document; the QML renders it without branching. Results are
cached locally for 60 s per endpoint — behind the key chain, so a lost key or
a switched endpoint is reflected immediately, never papered over by cache.
The refresh button runs `get-quota --force`, which skips the local cache and
asks the server to refresh its own with `?refresh=1`; the server rate-limits
that to its cache TTL, so a mashed button degrades to a normal read.

All network traffic is between the widget and your CLIProxyAPI server, using
an ordinary API key on a resource route: the widget cannot administer the
proxy even if its configuration leaks.

## Tests

```sh
for t in tests/test-*.sh; do bash "$t"; done
```

Everything runs offline against fixtures through a curl shim — including the
guard for the one silent bug this design fears most: `remainingFraction` is
*remaining*, and a full group must render as a full, healthy ring.

## License

MIT — see [LICENSE](LICENSE). Test harness layout descends from
[titeya/dms-claudecode](https://github.com/titeya/dms-claudecode). Provider
logo assets carry their own notices — see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
