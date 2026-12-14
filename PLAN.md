# dms-cliproxy-quota — plan

A DankMaterialShell taskbar plugin that renders provider quota and account health
straight from CLIProxyAPI, with no knowledge of which subscription or API sits behind
any provider. The goal: see quota at a glance without opening pi or any other tool.

Vocabulary is pinned in `CONTEXT.md`; this plan uses those terms.

## Source of truth

One endpoint, one ordinary API key, no fallback routes:

```
GET  {origin}/v0/resource/plugins/pi-bridge/usage
GET  {origin}/v0/resource/plugins/pi-bridge/usage?refresh=1
Authorization: Bearer <ordinary CLIProxyAPI api key>
X-Pi-Contract: 2
```

**Hard requirement: CLIProxyAPI with the
[`pi-bridge`](https://github.com/abix5/pi-cliproxyapi-bridge) plugin installed.**
Stock CLIProxyAPI cannot serve this widget: no management endpoint returns remaining
quota or reset times, and every management endpoint demands the full-admin management
key (verified against the official management API docs, 2026-08-28). The bridge is
what turns provider quota into a **resource** route readable with an ordinary API
key — the widget cannot administer the proxy even if its config leaks. This
requirement goes in the README's first section, and the widget enforces it at
runtime: a 404 on the route renders as "server has no quota plugin (pi-bridge)",
not a generic error. Anything else not-200 is shown as an error — no retry against
legacy paths, no sidecar.

`pi-bridge` is the only component that calls provider quota endpoints, and it caches
for 120 s precisely so clients poll it freely. The widget can never contribute to a
provider rate limit. A live capture is in `tests/fixtures/usage-contract2-live.json`.

### Why this and not the management API

| Candidate | Verdict |
| --- | --- |
| `GET /v0/management/usage` | Removed in current CLIProxyAPI; was in-memory only and wiped on restart |
| `GET /v0/management/usage-queue` | A destructive pop. Reading it steals records from any other consumer |
| `GET /v0/management/api-key-usage` | Non-destructive but request counts only, no quota |
| `GET /v0/management/auth-files` | Needs the management key — full admin handed to a taskbar widget |
| `pi-bridge/usage` | Health **and** normalized quota, ordinary key, cached 120 s server-side |

## The contract the widget renders

Contract version 2 (header), payload schema 1 (body):

```jsonc
{
  "schemaVersion": 1,
  "generatedAt": "…",
  "client": { "keyHint": "key-3fa…9c41" },
  "cache":  { "updatedAt": "…", "stale": false, "ttlMs": 120000 },
  "accounts": [{
    "provider": "claude", "account": "s***@example.com", "authIndex": "43b5…",
    "label": "…", "status": "active", "disabled": false, "unavailable": false,
    "priority": 10,                           // optional integer, default 0 (higher first)
    "success": 1163, "failed": 6, "lastRequestAt": "…",
    "supported": true, "error": "…",           // error optional
    "groups": [{
      "id": "five-hour", "label": "5h Session",
      "remainingFraction": 1, "resetTime": "…",  // resetTime optional
      "models": [{ "id": "…", "displayName": "…", "remainingFraction": 1, "resetTime": "…" }]
    }]
  }],
  "unsupportedProviders": []
}
```

**Agnosticism rules, non-negotiable** (enforced by `tests/test-qml-syntax.sh`):

1. No group id is ever special-cased. `five-hour`, `seven-day-fable`, `primary-window`
   are data. A provider that ships a new window tomorrow renders without a code change.
2. No provider name is ever special-cased beyond picking an icon, and an unknown
   provider gets a generic icon rather than being dropped.
3. `remainingFraction` is **remaining**, not used. Inverting it is a silent 100% error
   with no visible symptom.
4. An account with `groups: []` shows "no quota reported" — never 0%. Today
   `github-copilot` is exactly this case, with `error: upstream returned status 400`.
5. `supported: false` and `unsupportedProviders` are surfaced as informational, not as
   failures.

Pi's own footer (`status-quota.ts`) breaks rules 1–2 on purpose — it answers "how is
the model I'm typing at doing". This widget answers "how are all my providers doing"
and must not copy that mapping.

## Shape

**Popout — a carousel, one page per provider.** Arrows at the top navigate; the page
order is the server's order. Each page:

- Quota card: titled with the aggregate's account (the live account that took
  the newest request, or the worst live account in the highest-priority tier
  when none reports a request
  time) and its `lastRequestAt`, with the provider's warnings bell; one row
  per group of that account (click to pin/unpin that group on the taskbar),
  reset countdown from `resetTime`, a bar; then
  `priority` (when non-zero), `success`/`failed`, and `error`. The group equal
  to the aggregate is bold.
  Pace shows only when over pace.
- Account list ("Other accounts" when the quota card names one), one line
  each, expandable: every account except the one on the quota card, ranked by
  descending CLIProxyAPI `priority` (preserving server order on ties), including
  disabled ones labelled as disabled. The line: account-colour dot, masked
  label, state tags, lowest remaining percentage. Expanded: `status` when not
  active, `priority` when non-zero, `lastRequestAt`, `success`/`failed`
  counters, `error`, per-group bars (click to pin/unpin that account's group on
  the taskbar).
  Disabled and unavailable accounts render but never feed the aggregate.
  Unhealthy accounts get a red border.
- Usage: today's and the week's tokens and requests, tokens per day over the
  last seven calendar days, tokens per model. When per-account tokens are
  available for a provider with multiple accounts, day bars stack by account
  (unattributed usage grey, with a key) and account chips filter the section.
  Hovering a day lists its tokens per account with each account's models.
- Header: status line (loading, refreshing, `cache.updatedAt` age, stale, or the
  fetch error with the age of the last good data) and a refresh
  button hitting `?refresh=1` (server rate-limits that to its cache TTL, so a
  mashed button degrades to a normal read). A failed fetch keeps the last good
  data on screen with muted colours.

**Taskbar pill.** By default, ring = the focused provider's aggregate. Optional
settings (`pinnedQuotas` for `*` or comma-separated `provider`, `provider/group`,
or `provider/authIndex/group` — where the middle segment is the account's
`authIndex` — also toggled directly from provider tabs and quota rows in the
popout, and `showAllGroups` to render a ring and percentage for each group of
each shown provider) let a pill display multiple providers or pinned quota
metrics side by side (capped at 8 rings plus a `+N` badge) without changing the
default single-provider view. Clicking a provider icon or quota ring in the
pill focuses that provider (and expands and scrolls to the pinned account card
when account-pinned) before opening or switching the popout. If every
configured pin is missing from the current payload, the pill shows `—` and an
unavailable tooltip rather than substituting an unrelated provider. If a
displayed provider has
no groups, a dash/glyph instead of a ring. A provider has a problem (dot on its tab)
when **every** one of its accounts is troubled — `disabled`, `unavailable`, or
(when supported) in a non-active status. One used-up account beside a serving one
is not a problem. Warning glyph on the pill only when **every** tracked provider
has a problem. An error string on an account that is otherwise serving is degraded telemetry, shown in the detail, never a warning. Dimmed with `?`
when data is stale or the fetch failed — cached numbers are never presented as live.

**Focus persistence.** The focused provider is stored in plugin settings; if it
disappears from the payload, fall back to the first page.

**Per-provider opt-out.** A provider can be **untracked**: its problems stay off
the taskbar triangle and tab dot — the bell button on its page, mirrored by an
editable settings field. Its page always stays in the carousel; the widget
silences alarms, never hides data. Persisted as a comma-separated list in plugin
settings; the fetch script knows nothing about it.

**Settings.** Source (pi's config, the default, or manual endpoint + key), refresh
interval, and optional named instances (DMS plugin variants) so a bar can watch
multiple CLIProxyAPI servers side by side with independent endpoints, keys,
focus persistence, and per-instance cache/history files keyed by origin hash.

## Configuration sources

**Endpoint.** Default: `proxy.endpoint` from `~/.pi/agent/pi-cliproxyapi/config.json`
when that file exists, stripped to URL origin (pi stores the `/v1` OpenAI base; the
widget needs the root). Settings can override with a manual URL, also stripped to
origin. Users without pi enter the URL directly — pi is an optional convenience,
never a requirement.

**API key — a three-source chain, first hit wins, resolved in memory at every fetch,
never cached to disk, never hashed:**

1. Secret Service vault (KeePassXC, GNOME Keyring, or any freedesktop
   implementation), via a lookup command stored in settings. Documented default:
   `secret-tool lookup Title "cliproxyapi api key"` — any `secret-tool` invocation
   works, including lookup by `Uuid` for rename-proofing.
2. `proxy.apiKey` from pi's config when that file exists, resolving `!command` and
   `$ENV` forms the way pi's `resolveConfigValue` does.
3. A literal key typed into widget settings.

When every source fails (vault locked, no pi config, no literal), the widget says
"key unavailable" and dims — never a stale number shown as live. The README
recommends pointing pi's own config at the same vault lookup so the plaintext key
never sits on disk.

## Components

```
plugin.json              id cliproxyQuota, dependencies: [curl, jq]
get-quota                bash: key chain, fetch, contract pin, normalize, cache; flat JSON out
CliproxyQuotaWidget.qml  pill + carousel popout
CliproxyQuotaSettings.qml
translations.js
tests/                   fixtures + shell tests, harness from titeya/dms-claudecode
README.md
```

`get-quota` owns every decision that can fail: key chain, endpoint normalization,
HTTP, contract negotiation, staleness, aggregation, and flattening. The QML receives a
flat structure it renders without branching. Local cache TTL 60 s against the server's
120 s; `--force` skips it for the refresh button.

## Milestones

- **M1 — `get-quota` against the fixture.** Key chain, endpoint from pi config,
  fetch, contract version 2 pinned, normalize, aggregate, cache, `--force`. Tested
  offline against `tests/fixtures/`. Retarget CI to `main`; QML/translation tests
  skip (not fail) while no `.qml` exists.
- **M2 — pill.** Focused-provider ring, all-providers warning glyph, stale dimming.
  First installable build.
- **M3 — carousel popout.** Provider pages, arrows, aggregate headline, expandable
  account list, reset countdowns, refresh button.
- **M4 — settings.** Source selection, manual endpoint + key, interval, focus
  persistence.
- **M5 — packaging.** README with the pi-bridge requirement stated in its first
  section, screenshot, CI green on shell tests and QML syntax check.

## Risks

- **R1 — literal key in the DMS config.** Only the chain's last resort; the vault and
  pi's config come first, and the README says plainly what the literal form costs.
- **R2 — drift.** Two independent version numbers: pin **contract version** 2 via the
  header and compare the echoed `X-Pi-Contract-Latest`; check **payload schema** 1 in
  the body. Surface a one-line notice when either moves rather than silently parsing
  an old shape.
- **R3 — endpoint may be internal-only.** A CLIProxyAPI reachable only on LAN or
  VPN is the common deployment. Off-network the widget says "unreachable" and dims,
  never presents the last good numbers as current.
- **R4 — provider shape changes upstream.** Absorbed by `pi-bridge`, which describes
  provider layouts in config rather than code. The widget inherits that immunity only
  as long as it keeps agnosticism rule 1.
- **R5 — remaining vs used inversion.** Guarded by a fixture test asserting that a
  group at `remainingFraction: 1` renders full and healthy.
- **R6 — locked vault.** Sources 1 and 2 of the key chain both go through the vault
  now. Locked vault ⇒ dimmed widget until unlock (and `/cliproxyapi` reload for pi if
  it started locked). Accepted; the alternative is a plaintext key on disk.
