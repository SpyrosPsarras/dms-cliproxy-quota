#!/usr/bin/env bash
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
GET_QUOTA="$SCRIPT_DIR/get-quota"
FIXTURES="$SCRIPT_DIR/tests/fixtures"
PASS=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "  PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1" >&2; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

setup() {
    rm -rf "$TMP/shim" "$TMP/cache"
    mkdir -p "$TMP/shim" "$TMP/cache"
    export SHIM_DIR="$TMP/shim"
    export SHIM_BODY_FILE="$FIXTURES/usage-contract2-live.json"
    unset SHIM_STATUS SHIM_FAIL SHIM_HEADERS_FILE 2>/dev/null || true
    cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy.test/v1", "apiKey": "test-key-123" } }
CFG
    export CLIPROXY_QUOTA_PI_CONFIG="$TMP/pi-config.json"
    export XDG_CACHE_HOME="$TMP/cache"
    export CLIPROXY_QUOTA_VAULT_CMD=""
    unset CLIPROXY_QUOTA_ENDPOINT CLIPROXY_QUOTA_KEY CLIPROXY_QUOTA_NO_PI_FALLBACK 2>/dev/null || true
}

run_script() {
    PATH="$SCRIPT_DIR/tests/shim:$PATH" bash "$GET_QUOTA" "$@"
}

echo "=== Test 1: normalizes the live fixture ==="
setup
OUT="$(run_script)"
if jq -e '.status == "ok"' <<<"$OUT" >/dev/null; then
    pass "status is ok"
else
    fail "status is not ok: $(jq -r '.status // "missing"' <<<"$OUT" 2>/dev/null)"
fi
if [ "$(jq -r '.providers | length' <<<"$OUT")" = "3" ]; then
    pass "three providers, server order preserved"
else
    fail "expected 3 providers, got $(jq -r '.providers | length' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].provider' <<<"$OUT")" = "claude" ]; then
    pass "first provider is claude (server order)"
else
    fail "first provider is $(jq -r '.providers[0].provider' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].aggregate' <<<"$OUT")" = "0" ]; then
    pass "claude aggregate is the worst group of its live account"
else
    fail "claude aggregate: $(jq -r '.providers[0].aggregate' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[1].aggregate' <<<"$OUT")" = "null" ]; then
    pass "disabled codex account is excluded from the aggregate"
else
    fail "codex aggregate should be null, got $(jq -r '.providers[1].aggregate' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[1].accounts[0].disabled' <<<"$OUT")" = "true" ]; then
    pass "disabled account still listed, labelled disabled"
else
    fail "disabled account missing from output"
fi
if [ "$(jq -r '.updatedAt' <<<"$OUT")" = "2026-08-26T13:28:29Z" ]; then
    pass "updatedAt carries the server cache timestamp"
else
    fail "updatedAt: $(jq -r '.updatedAt' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].accounts[0].groups[1].label' <<<"$OUT")" = "7d Weekly" ] \
   && [ "$(jq -r '.providers[0].accounts[0].groups[1].resetTime' <<<"$OUT")" = "2026-08-27T03:00:00.146057+00:00" ]; then
    pass "group label and resetTime pass through for the popout bars"
else
    fail "group label/resetTime mangled: $(jq -c '.providers[0].accounts[0].groups[1]' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[2].accounts[0].noQuota' <<<"$OUT")" = "true" ]; then
    pass "groupless account flagged noQuota"
else
    fail "groupless account not flagged noQuota"
fi
if [ "$(jq -r '.providers[2].aggregate' <<<"$OUT")" = "null" ]; then
    pass "groupless account never renders as 0%"
else
    fail "groupless copilot aggregate should be null"
fi

echo "=== Test 2: transport — origin strip, auth, contract pin ==="
setup
run_script >/dev/null
CALL="$(head -1 "$TMP/shim/calls.log")"
case "$CALL" in
    *"https://proxy.test/v0/resource/plugins/pi-bridge/usage"*)
        pass "endpoint stripped to origin, bridge route appended" ;;
    *)  fail "URL wrong: $CALL" ;;
esac
case "$CALL" in
    *"Authorization: Bearer test-key-123"*) pass "ordinary key sent as Bearer" ;;
    *) fail "Authorization header missing" ;;
esac
case "${CALL%% | stdin:*}" in
    *"test-key-123"*) fail "key visible in curl argv" ;;
    *) pass "key kept out of curl argv" ;;
esac
case "$CALL" in
    *"X-Pi-Contract: 2"*) pass "contract version 2 pinned" ;;
    *) fail "X-Pi-Contract header missing" ;;
esac

echo "=== Test 3: remainingFraction is remaining — full stays full ==="
setup
export SHIM_BODY_FILE="$FIXTURES/usage-healthy.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].aggregate' <<<"$OUT")" = "1" ]; then
    pass "aggregate 1 survives normalization (never inverted to used)"
else
    fail "healthy aggregate: $(jq -r '.providers[0].aggregate' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].accounts[0].groups[0].remainingFraction' <<<"$OUT")" = "1" ]; then
    pass "group fraction passed through as remaining"
else
    fail "group fraction mangled"
fi

echo "=== Test 3b: account used last wins across accounts ==="
setup
export SHIM_BODY_FILE="$FIXTURES/usage-multi-account.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].aggregate' <<<"$OUT")" = "0.7" ]; then
    pass "aggregate is the bottleneck of the live account used last"
else
    fail "multi-account aggregate: $(jq -r '.providers[0].aggregate' <<<"$OUT")"
fi
if [ "$(jq -r '[.providers[] | select(.provider == "acme")] | length' <<<"$OUT")" = "1" ]; then
    pass "two accounts of one provider collapse into one provider entry"
else
    fail "acme provider entries: $(jq -r '[.providers[] | select(.provider == "acme")] | length' <<<"$OUT")"
fi

if jq -e '[.providers[0].accounts[].headline] == [false, true]' <<<"$OUT" >/dev/null; then
    pass "only the newest-request live account is marked headline"
else
    fail "headline markers: $(jq -c '[.providers[0].accounts[].headline]' <<<"$OUT")"
fi
if jq -e '[.providers[] | select(.provider == "legacy") | .accounts[].headline] == [false]' <<<"$OUT" >/dev/null; then
    pass "provider with no live account has no headline marker"
else
    fail "non-live account should have headline false"
fi
setup
jq '.accounts[].account = "a***@example.com"' "$FIXTURES/usage-multi-account.json" > "$TMP/same-mask.json"
export SHIM_BODY_FILE="$TMP/same-mask.json"
OUT="$(run_script)"
if jq -e '[.providers[0].accounts[].headline] == [false, true]' <<<"$OUT" >/dev/null; then
    pass "accounts with the same masked name get one headline marker"
else
    fail "same-mask headline markers: $(jq -c '[.providers[0].accounts[].headline]' <<<"$OUT")"
fi

echo "=== Test 3e: the account used last drives the aggregate ==="
setup
jq '(.accounts[0].lastRequestAt) = "2026-08-26T11:26:00.5-02:00"' \
    "$FIXTURES/usage-multi-account.json" > "$TMP/last-used.json"
export SHIM_BODY_FILE="$TMP/last-used.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].aggregate' <<<"$OUT")" = "0.2" ]; then
    pass "newest request wins across mixed offsets (13:26Z beats 13:25Z)"
else
    fail "last-used aggregate: $(jq -r '.providers[0].aggregate' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].lastRequestEpoch' <<<"$OUT")" = "$(jq -n '("2026-08-26T13:26:00Z" | fromdateiso8601) + 0.5')" ]; then
    pass "provider lastRequestEpoch is its newest request"
else
    fail "lastRequestEpoch: $(jq -r '.providers[0].lastRequestEpoch' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[] | select(.provider == "legacy") | .lastRequestEpoch' <<<"$OUT")" = "null" ]; then
    pass "provider with no request time has null lastRequestEpoch"
else
    fail "legacy lastRequestEpoch should be null"
fi
setup
jq '.accounts[].lastRequestAt = null' "$FIXTURES/usage-multi-account.json" > "$TMP/never-used.json"
export SHIM_BODY_FILE="$TMP/never-used.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].aggregate' <<<"$OUT")" = "0.2" ]; then
    pass "no request times: worst live account wins"
else
    fail "never-used aggregate: $(jq -r '.providers[0].aggregate' <<<"$OUT")"
fi
if jq -e '[.providers[0].accounts[].headline] == [true, false]' <<<"$OUT" >/dev/null; then
    pass "worst live account is marked headline when request times are absent"
else
    fail "fallback headline markers: $(jq -c '[.providers[0].accounts[].headline]' <<<"$OUT")"
fi

setup
jq '.accounts[0].lastRequestAt = "2026-08-26T15:26Z" | .accounts[1].lastRequestAt = "2026-13-45T99:99:99Z"' \
    "$FIXTURES/usage-multi-account.json" > "$TMP/bad-time.json"
export SHIM_BODY_FILE="$TMP/bad-time.json"
OUT="$(run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "ok" ] && [ "$(jq -r '.providers[0].aggregate' <<<"$OUT")" = "0.2" ]; then
    pass "unparsable request times read as none, document still builds"
else
    fail "bad timestamps: $(jq -c '{status, a: .providers[0].aggregate}' <<<"$OUT")"
fi
setup
jq '.accounts[1].disabled = true | .accounts[1].lastRequestAt = "2026-08-26T23:00:00Z"' \
    "$FIXTURES/usage-multi-account.json" > "$TMP/disabled-newest.json"
export SHIM_BODY_FILE="$TMP/disabled-newest.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].lastRequestEpoch' <<<"$OUT")" = "$(jq -n '"2026-08-26T13:20:00Z" | fromdateiso8601')" ]; then
    pass "non-live accounts do not make a provider active"
else
    fail "disabled lastRequestEpoch: $(jq -r '.providers[0].lastRequestEpoch' <<<"$OUT")"
fi

echo "=== Test 3d: supported:false is informational, never a failure ==="
setup
export SHIM_BODY_FILE="$FIXTURES/usage-multi-account.json"
OUT="$(run_script)"
if [ "$(jq -r '.anyProblem' <<<"$OUT")" = "false" ]; then
    pass "unsupported account's error does not raise anyProblem"
else
    fail "anyProblem raised by a supported:false account"
fi
if [ "$(jq -r '.providers[] | select(.provider == "legacy") | .problem' <<<"$OUT")" = "false" ]; then
    pass "unsupported provider not flagged as problem"
else
    fail "supported:false provider flagged as problem"
fi

echo "=== Test 3f: an account in a non-active status never sets the headline ==="
setup
jq '.accounts[1].status = "error"' "$FIXTURES/usage-multi-account.json" > "$TMP/error-status.json"
export SHIM_BODY_FILE="$TMP/error-status.json"
OUT="$(run_script)"
if jq -e '[.providers[0].accounts[].headline] == [true, false]' <<<"$OUT" >/dev/null; then
    pass "the serving account wins over a newer one in error"
else
    fail "error-status headline: $(jq -c '[.providers[0].accounts[].headline]' <<<"$OUT")"
fi

echo "=== Test 3c: aggregateGroups carry the winning account's group view ==="
setup
export SHIM_BODY_FILE="$FIXTURES/usage-multi-account.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].aggregateGroups | length' <<<"$OUT")" = "2" ] \
   && [ "$(jq -r '.providers[0].aggregateGroups[1].remainingFraction' <<<"$OUT")" = "0.7" ]; then
    pass "headline groups come from the winning live account"
else
    fail "aggregateGroups wrong: $(jq -c '.providers[0].aggregateGroups' <<<"$OUT")"
fi
export SHIM_BODY_FILE="$FIXTURES/usage-contract2-live.json"
OUT="$(run_script --force)"
if [ "$(jq -r '.providers[1].aggregateGroups | length' <<<"$OUT")" = "0" ]; then
    pass "provider with no live account has empty aggregateGroups"
else
    fail "disabled-only provider should have no aggregate view"
fi

echo "=== Test 4: key resolution — !command form ==="
setup
cat > "$TMP/pi-config.json" <<CFG
{ "proxy": { "endpoint": "https://proxy.test/v1", "apiKey": "!printf cmd-resolved-key" } }
CFG
run_script >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"Bearer cmd-resolved-key"*) pass "!command key resolved at fetch time" ;;
    *) fail "!command key not resolved" ;;
esac

echo "=== Test 4b: key resolution — \$ENV form and whitespace trim ==="
setup
cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy.test/v1", "apiKey": "$TEST_QUOTA_KEY" } }
CFG
TEST_QUOTA_KEY="env-resolved-key" run_script >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"Bearer env-resolved-key"*) pass "\$ENV key resolved from the environment" ;;
    *) fail "\$ENV key not resolved" ;;
esac
setup
cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy.test/v1", "apiKey": "  padded-key  " } }
CFG
run_script >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"Bearer padded-key"*) pass "literal key trimmed like pi's resolveConfigValue" ;;
    *) fail "padded literal not trimmed" ;;
esac

echo "=== Test 5: local cache — TTL respected, --force bypasses ==="
setup
run_script >/dev/null
run_script >/dev/null
if [ "$(wc -l < "$TMP/shim/calls.log")" = "1" ]; then
    pass "second run within TTL served from local cache"
else
    fail "cache miss: $(wc -l < "$TMP/shim/calls.log") HTTP calls"
fi
CACHE_OUT=$(find "$TMP/cache" -name 'output-*.json')
jq -c '. + {origin: "legacy"} | del(.source)' "$CACHE_OUT" > "$CACHE_OUT.tmp" && mv "$CACHE_OUT.tmp" "$CACHE_OUT"
HIT=$(run_script)
if [ "$(jq -r '.source | length' <<<"$HIT")" = "16" ] && [ "$(jq -r 'has("origin")' <<<"$HIT")" = "false" ]; then
    pass "a cache hit carries the proxy id and never an older origin field"
else
    fail "cache hit shape: $HIT"
fi
run_script --force >/dev/null
if [ "$(wc -l < "$TMP/shim/calls.log")" = "2" ]; then
    pass "--force bypasses the local cache"
else
    fail "--force did not refetch"
fi

echo "=== Test 7: key chain — vault, pi config, literal ==="
setup
CLIPROXY_QUOTA_VAULT_CMD="printf vault-key" run_script >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"Bearer vault-key"*) pass "vault command wins over pi config" ;;
    *) fail "vault key not used: $(head -1 "$TMP/shim/calls.log")" ;;
esac
setup
CLIPROXY_QUOTA_VAULT_CMD="false" run_script >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"Bearer test-key-123"*) pass "failing vault command falls through to pi config" ;;
    *) fail "fallthrough to pi config broken: $(head -1 "$TMP/shim/calls.log")" ;;
esac
setup
cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy.test/v1" } }
CFG
CLIPROXY_QUOTA_KEY="literal-key" run_script >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"Bearer literal-key"*) pass "keyless pi config falls through to the literal" ;;
    *) fail "literal fallback broken: $(head -1 "$TMP/shim/calls.log")" ;;
esac

echo "=== Test 8: endpoint override — beats pi config, origin-stripped ==="
setup
CLIPROXY_QUOTA_ENDPOINT="https://other.test/v1/extra?x=1" run_script >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"https://other.test/v0/resource/plugins/pi-bridge/usage"*)
        pass "endpoint override beats pi config and is stripped to origin" ;;
    *)  fail "override URL wrong: $(head -1 "$TMP/shim/calls.log")" ;;
esac

echo "=== Test 9: no pi at all — override endpoint + literal key suffice ==="
setup
export CLIPROXY_QUOTA_PI_CONFIG="$TMP/does-not-exist.json"
OUT="$(CLIPROXY_QUOTA_ENDPOINT="https://solo.test/v1" CLIPROXY_QUOTA_KEY="solo-key" run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "ok" ]; then
    pass "widget works without pi installed"
else
    fail "pi-less run failed: $(jq -r '.status' <<<"$OUT")"
fi
case "$(head -1 "$TMP/shim/calls.log")" in
    *"https://solo.test/v0/"*"Bearer solo-key"*|*"Bearer solo-key"*)
        pass "pi-less run used the override endpoint and literal key" ;;
    *)  fail "pi-less call wrong: $(head -1 "$TMP/shim/calls.log")" ;;
esac

echo "=== Test 5b: cache never outlives the key chain or the endpoint ==="
setup
run_script >/dev/null
cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy.test/v1" } }
CFG
OUT="$(run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "no-key" ]; then
    pass "losing all key sources yields no-key, not cached numbers"
else
    fail "cache served despite missing key: $(jq -r '.status' <<<"$OUT")"
fi
setup
run_script >/dev/null
OUT="$(CLIPROXY_QUOTA_ENDPOINT='https://other.test' SHIM_FAIL=1 run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "unreachable" ]; then
    pass "switching endpoints never serves the previous endpoint's cache"
else
    fail "cross-endpoint cache leak: $(jq -r '.status' <<<"$OUT")"
fi

echo "=== Test 5c: --force asks the server to refresh too ==="
setup
run_script --force >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"/v0/resource/plugins/pi-bridge/usage?refresh=1"*) pass "forced run carries ?refresh=1 for the server cache" ;;
    *) fail "forced URL lacks ?refresh=1: $(head -1 "$TMP/shim/calls.log")" ;;
esac
run_script >/dev/null 2>&1 || true
setup
run_script >/dev/null
case "$(head -1 "$TMP/shim/calls.log")" in
    *"?refresh=1"*) fail "ordinary run must NOT force the server cache" ;;
    *) pass "ordinary run reads the server cache normally" ;;
esac

echo "=== Test 6: no key anywhere — states it, exits cleanly ==="
setup
cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy.test/v1" } }
CFG
OUT="$(run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "no-key" ]; then
    pass "missing key reported as status no-key"
else
    fail "status: $(jq -r '.status' <<<"$OUT" 2>/dev/null)"
fi
if [ ! -s "$TMP/shim/calls.log" ] 2>/dev/null || [ ! -e "$TMP/shim/calls.log" ]; then
    pass "no HTTP call attempted without a key"
else
    fail "HTTP call made despite missing key"
fi

echo "=== Test 7: health flags — anyProblem across providers ==="
setup
OUT="$(run_script)"
if [ "$(jq -r '.anyProblem' <<<"$OUT")" = "true" ]; then
    pass "not-serving account anywhere raises anyProblem"
else
    fail "anyProblem: $(jq -r '.anyProblem' <<<"$OUT")"
fi
if [ "$(jq -r '.drift' <<<"$OUT")" = "false" ]; then
    pass "matching contract and schema report no drift"
else
    fail "drift should be false: $(jq -r '.drift' <<<"$OUT")"
fi
setup
export SHIM_BODY_FILE="$FIXTURES/usage-healthy.json"
OUT="$(run_script)"
if [ "$(jq -r '.anyProblem' <<<"$OUT")" = "false" ]; then
    pass "healthy accounts leave anyProblem false"
else
    fail "healthy anyProblem: $(jq -r '.anyProblem' <<<"$OUT")"
fi

echo "=== Test 7b: serving state decides problem, not the error string ==="
setup
OUT="$(run_script)"
if [ "$(jq -r '.providers[] | select(.provider == "github-copilot") | .problem' <<<"$OUT")" = "false" ]; then
    pass "active account with an error string is not a problem"
else
    fail "telemetry error flagged as problem"
fi
setup
export SHIM_BODY_FILE="$FIXTURES/usage-stale.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[] | select(.provider == "beta") | .problem' <<<"$OUT")" = "true" ] \
   && [ "$(jq -r '.anyProblem' <<<"$OUT")" = "true" ]; then
    pass "non-active status raises the problem flag"
else
    fail "status:error account not flagged: $(jq -c '.providers' <<<"$OUT")"
fi

echo "=== Test 7c: a provider is a problem only when every account is troubled ==="
setup
jq '(.accounts[] | select(.account == "a***@example.com")).unavailable = true' \
    "$FIXTURES/usage-multi-account.json" > "$TMP/one-troubled.json"
export SHIM_BODY_FILE="$TMP/one-troubled.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[] | select(.provider == "acme") | .problem' <<<"$OUT")" = "false" ]; then
    pass "one troubled account beside a serving one is not a provider problem"
else
    fail "acme flagged with a serving account left"
fi
setup
jq '(.accounts[] | select(.provider == "acme")).unavailable = true' \
    "$FIXTURES/usage-multi-account.json" > "$TMP/all-troubled.json"
export SHIM_BODY_FILE="$TMP/all-troubled.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[] | select(.provider == "acme") | .problem' <<<"$OUT")" = "true" ]; then
    pass "every account troubled raises the provider problem"
else
    fail "acme not flagged with all accounts troubled"
fi

echo "=== Test 8: 404 — the bridge requirement, stated exactly ==="
setup
export SHIM_STATUS=404
OUT="$(run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "no-plugin" ]; then
    pass "404 reported as status no-plugin"
else
    fail "404 status: $(jq -r '.status' <<<"$OUT")"
fi
if [ "$(jq -r '.error' <<<"$OUT")" = "server has no quota plugin (pi-bridge)" ]; then
    pass "bridge requirement message rendered verbatim"
else
    fail "404 error: $(jq -r '.error' <<<"$OUT")"
fi
if [ "$(jq -r '.stale' <<<"$OUT")" = "true" ] \
   && [ "$(jq -r '.anyProblem' <<<"$OUT")" = "false" ] \
   && [ "$(jq -r '.drift' <<<"$OUT")" = "false" ]; then
    pass "terminal document carries the uniform stale/anyProblem/drift shape"
else
    fail "terminal document shape wrong: $OUT"
fi

echo "=== Test 9: connection failure — unreachable, stale ==="
setup
export SHIM_FAIL=1
OUT="$(run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "unreachable" ]; then
    pass "curl failure reported as status unreachable"
else
    fail "failure status: $(jq -r '.status' <<<"$OUT")"
fi
if [ "$(jq -r '.stale' <<<"$OUT")" = "true" ] && [ "$(jq -r '.providers | length' <<<"$OUT")" = "0" ]; then
    pass "unreachable carries no providers and is stale"
else
    fail "unreachable shape wrong: $OUT"
fi
SOURCE=$(printf '%s' "https://proxy.test" | sha256sum | cut -c1-16)
CRED_URL=$(printf 'https://%s:%s@%s' user s3cr3t proxy.test/v1)
NOKEY=$(CLIPROXY_QUOTA_PI_CONFIG=/nonexistent CLIPROXY_QUOTA_ENDPOINT="$CRED_URL" run_script)
if [ "$(jq -r '.source' <<<"$OUT")" = "$SOURCE" ] \
   && [ "$(jq -r '.source' <<<"$(SHIM_FAIL='' run_script --force)")" = "$SOURCE" ] \
   && [ "$(jq -r '.status' <<<"$NOKEY")" = "no-key" ] && [ "$(jq -r '.source | length' <<<"$NOKEY")" = "16" ] \
   && ! grep -q s3cr3t <<<"$NOKEY"; then
    pass "every result names its proxy by an opaque id, also before the key resolves, never with credentials"
else
    fail "unreachable shape wrong: $OUT"
fi

echo "=== Test 10: server-side stale cache is reported stale ==="
setup
export SHIM_BODY_FILE="$FIXTURES/usage-stale.json"
OUT="$(run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "ok" ] && [ "$(jq -r '.stale' <<<"$OUT")" = "true" ]; then
    pass "server cache.stale passes through as stale"
else
    fail "stale fixture: status=$(jq -r '.status' <<<"$OUT") stale=$(jq -r '.stale' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[] | select(.provider == "acme") | .aggregate' <<<"$OUT")" = "1" ]; then
    pass "stale payload still carries its numbers"
else
    fail "stale aggregate: $(jq -r '.providers[] | select(.provider == \"acme\") | .aggregate' <<<"$OUT")"
fi

echo "=== Test 11: drift — newer contract echoed, foreign payload schema ==="
setup
printf 'HTTP/2 200\r\nx-pi-contract: 2\r\nx-pi-contract-latest: 3\r\n\r\n' > "$TMP/headers-latest-3"
export SHIM_HEADERS_FILE="$TMP/headers-latest-3"
OUT="$(run_script)"
if [ "$(jq -r '.drift' <<<"$OUT")" = "true" ]; then
    pass "contract latest 3 raises drift"
else
    fail "latest-3 drift: $(jq -r '.drift' <<<"$OUT")"
fi
if [ "$(jq -r '.contractLatest' <<<"$OUT")" = "3" ]; then
    pass "echoed latest surfaced for the notice"
else
    fail "contractLatest: $(jq -r '.contractLatest' <<<"$OUT")"
fi
setup
jq '.schemaVersion = 2' "$FIXTURES/usage-healthy.json" > "$TMP/schema2.json"
export SHIM_BODY_FILE="$TMP/schema2.json"
OUT="$(run_script)"
if [ "$(jq -r '.drift' <<<"$OUT")" = "true" ]; then
    pass "payload schema other than 1 raises drift"
else
    fail "schema-2 drift: $(jq -r '.drift' <<<"$OUT")"
fi

echo "=== Test 12: window duration — server field wins, label pattern fills in ==="
setup
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].aggregateGroups[0].windowSeconds' <<<"$OUT")" = "18000" ]; then
    pass "5h label parses to 18000 seconds"
else
    fail "5h windowSeconds: $(jq -r '.providers[0].aggregateGroups[0].windowSeconds' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[1].accounts[0].groups[0].windowSeconds' <<<"$OUT")" = "2592000" ]; then
    pass "30d label parses to 2592000 seconds"
else
    fail "30d windowSeconds: $(jq -r '.providers[1].accounts[0].groups[0].windowSeconds' <<<"$OUT")"
fi
setup
export SHIM_BODY_FILE="$FIXTURES/usage-healthy.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].aggregateGroups[0].windowSeconds' <<<"$OUT")" = "null" ]; then
    pass "unparsable label yields null windowSeconds"
else
    fail "expected null windowSeconds: $(jq -r '.providers[0].aggregateGroups[0].windowSeconds' <<<"$OUT")"
fi
setup
export SHIM_BODY_FILE="$FIXTURES/usage-multi-account.json"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].aggregateGroups[0].windowSeconds' <<<"$OUT")" = "900" ]; then
    pass "server windowSeconds passes through untouched"
else
    fail "server windowSeconds: $(jq -r '.providers[0].aggregateGroups[0].windowSeconds' <<<"$OUT")"
fi

echo "=== Test 13: requests-per-day activity from local history ==="
setup
export SHIM_BODY_FILE="$FIXTURES/usage-multi-account.json"
HIST="$TMP/cache/cliproxy-quota/history-$(printf '%s' "https://proxy.test" | sha256sum | cut -c1-16).jsonl"
mkdir -p "$(dirname "$HIST")"
YD=$(( $(date +%s) - 86400 ))
printf '{"ts":%s,"providers":[{"provider":"acme","success":2,"failed":0}]}\n' "$YD" > "$HIST"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].activity[-1].requests' <<<"$OUT")" = "10" ]; then
    pass "today's requests are the delta against yesterday's counter"
else
    fail "activity delta: $(jq -c '.providers[0].activity' <<<"$OUT")"
fi
if [ "$(wc -l < "$HIST")" = "2" ]; then
    pass "fetch appended today's snapshot to the history"
else
    fail "history lines: $(wc -l < "$HIST")"
fi
EARLIER=$(( $(date +%s) - 60 ))
printf '{"ts":%s,"providers":[{"provider":"acme","success":500,"failed":9}]}\n{"ts":%s,"providers":[{"provider":"acme","success":530,"failed":9}]}\n' "$YD" "$EARLIER" > "$HIST"
OUT="$(run_script --force)"
if [ "$(jq -r '.providers[0].activity[-1].requests' <<<"$OUT")" = "42" ]; then
    pass "restart mid-day: pre-restart delta kept, new counter counted after"
else
    fail "reset delta: $(jq -c '.providers[0].activity' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].activity | length' <<<"$OUT")" = "1" ]; then
    pass "several snapshots on one day collapse into one bar"
else
    fail "days: $(jq -c '.providers[0].activity' <<<"$OUT")"
fi
setup
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].activity | length' <<<"$OUT")" = "0" ]; then
    pass "first run ever has an empty activity list, never invented numbers"
else
    fail "first-run activity: $(jq -c '.providers[0].activity' <<<"$OUT")"
fi

echo "=== Test 13b: tokens per model per day from local history ==="
setup
export SHIM_BODY_FILE="$FIXTURES/usage-models.json"
HIST="$TMP/cache/cliproxy-quota/history-$(printf '%s' "https://proxy.test" | sha256sum | cut -c1-16).jsonl"
mkdir -p "$(dirname "$HIST")"
YD=$(( $(date +%s) - 86400 ))
printf '{"ts":%s,"providers":[{"provider":"acme","success":2,"failed":0,"tokens":{"alpha-large":500,"alpha-small":50}}]}\n' "$YD" > "$HIST"
OUT="$(run_script)"
if [ "$(jq -r '.providers[0].activity[-1].tokens["alpha-large"]' <<<"$OUT")" = "1050" ]; then
    pass "today's token delta per model is the diff against yesterday's cumulative"
else
    fail "token delta: $(jq -c '.providers[0].activity' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].activity[-1].tokens["alpha-small"]' <<<"$OUT")" = "70" ]; then
    pass "second model gets its own delta"
else
    fail "second model delta: $(jq -c '.providers[0].activity[-1].tokens' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].activity[-1].tokens["alpha-new"]' <<<"$OUT")" = "30" ]; then
    pass "a model absent from yesterday's snapshot shows its full cumulative as today's delta"
else
    fail "new model delta: $(jq -c '.providers[0].activity[-1].tokens' <<<"$OUT")"
fi
if grep -q '"tokens":{' "$HIST"; then
    pass "fetch appended today's cumulative token snapshot to the history"
else
    fail "history snapshot lacks tokens"
fi
if [ "$(jq -r '[.providers[] | select(.provider == "legacy")][0].activity | length' <<<"$OUT")" = "0" ]; then
    pass "provider with no history has no invented token days"
else
    fail "legacy activity: $(jq -c '.providers[2].activity' <<<"$OUT")"
fi
printf '{"ts":%s,"providers":[{"provider":"acme","success":900,"failed":0,"tokens":{"alpha-large":9000,"alpha-small":900}}]}\n' "$YD" > "$HIST"
OUT="$(run_script --force)"
if [ "$(jq -c '.providers[0].activity[-1].tokens' <<<"$OUT")" = '{"alpha-large":1550,"alpha-new":30,"alpha-small":120}' ]; then
    pass "token counter reset counts the new cumulative as post-restart usage"
else
    fail "token reset: $(jq -c '.providers[0].activity[-1].tokens' <<<"$OUT")"
fi
if [ "$(jq -r '.providers[0].activity[-1].requests' <<<"$OUT")" = "5" ]; then
    pass "request counter reset counts the new cumulative alongside tokens"
else
    fail "request delta after reset: $(jq -c '.providers[0].activity[-1]' <<<"$OUT")"
fi
printf '{"ts":%s,"providers":[{"provider":"acme","success":2,"failed":0,"tokens":{"alpha-large":500,"alpha-gone":80}}]}\n' "$YD" > "$HIST"
OUT="$(run_script --force)"
if [ "$(jq -r '.providers[0].activity[-1].tokens | has("alpha-gone")' <<<"$OUT")" = "false" ]; then
    pass "a model that vanished from the server is not counted as a reset"
else
    fail "vanished model: $(jq -c '.providers[0].activity[-1].tokens' <<<"$OUT")"
fi

echo "=== Test 13c: per-account activity from local history ==="
setup
export SHIM_BODY_FILE="$FIXTURES/usage-account-tokens.json"
mkdir -p "$(dirname "$HIST")"
printf '{"ts":%s,"providers":[{"provider":"acme","success":3,"failed":1,"tokens":{"m":110},"accounts":[{"authIndex":"2222222222222222","success":1,"failed":0,"tokens":{"m":10}},{"authIndex":"1111111111111111","success":2,"failed":1,"tokens":{"m":100,"gone":15}}]}]}\n' "$YD" > "$HIST"
OUT="$(run_script)"
if jq -e '[.providers[0].accounts[].authIndex] == ["1111111111111111", "2222222222222222"]' <<<"$OUT" >/dev/null; then
    pass "output carries authIndex per account"
else
    fail "output carries authIndex per account: $(jq -c '[.providers[0].accounts[].authIndex]' <<<"$OUT")"
fi
if jq -e '.providers[0].activity[-1].accounts == {
    "1111111111111111": {requests: 3, failed: 1, tokens: {m: 60}},
    "2222222222222222": {requests: 2, failed: 1, tokens: {m: 30}}
}' <<<"$OUT" >/dev/null; then
    pass "per-account day deltas"
else
    fail "per-account day deltas: $(jq -c '.providers[0].activity[-1].accounts' <<<"$OUT")"
fi
if tail -n 1 "$HIST" | jq -e '[.providers[].accounts[]] == [
    {authIndex: "1111111111111111", success: 5, failed: 2, tokens: {m: 160}},
    {authIndex: "2222222222222222", success: 3, failed: 1, tokens: {m: 40}},
    {authIndex: "3333333333333333", success: 0, failed: 0, tokens: {}}
]' >/dev/null; then
    pass "history stores cumulative account counters and defaults missing tokens to an empty object"
else
    fail "history lacks cumulative account counters"
fi

printf '{"ts":%s,"providers":[{"provider":"acme","success":10,"failed":4,"tokens":{"m":540},"accounts":[{"authIndex":"1111111111111111","success":7,"failed":3,"tokens":{"m":500}},{"authIndex":"2222222222222222","success":3,"failed":1,"tokens":{"m":40}}]}]}\n' "$YD" > "$HIST"
jq '.accounts[0].tokens.m = 20 | .models[0].total = 60' "$SHIM_BODY_FILE" > "$TMP/usage-reset.json"
OUT="$(SHIM_BODY_FILE="$TMP/usage-reset.json" run_script --force)"
if jq -e '.providers[0].activity[-1].accounts["1111111111111111"] == {requests: 5, failed: 2, tokens: {m: 20}}' <<<"$OUT" >/dev/null; then
    pass "account counter reset uses delta rule"
else
    fail "account counter reset uses delta rule: $(jq -c '.providers[0].activity[-1].accounts' <<<"$OUT")"
fi

printf '{"ts":%s,"providers":[{"provider":"acme","success":3,"failed":1,"tokens":{"m":110}}]}\n' "$YD" > "$HIST"
OUT="$(run_script --force)"
if jq -e '.providers[0].activity[-1] | (has("accounts") | not) and .tokens == {m: 90}' <<<"$OUT" >/dev/null; then
    pass "no split when previous snapshot lacks accounts"
else
    fail "no split when previous snapshot lacks accounts: $(jq -c '.providers[0].activity[-1]' <<<"$OUT")"
fi

printf '{"ts":%s,"providers":[{"provider":"acme","success":2,"failed":1,"tokens":{"m":100},"accounts":[{"authIndex":"1111111111111111","success":2,"failed":1,"tokens":{"m":100}}]}]}\n' "$YD" > "$HIST"
OUT="$(run_script --force)"
if jq -e '.providers[0].activity[-1].accounts["2222222222222222"] == {requests: 3, failed: 1, tokens: {m: 40}}' <<<"$OUT" >/dev/null; then
    pass "account missing from previous snapshot counts from zero"
else
    fail "account missing from previous snapshot counts from zero: $(jq -c '.providers[0].activity[-1].accounts' <<<"$OUT")"
fi

printf '{"ts":%s,"providers":[{"provider":"acme","success":1,"failed":0,"tokens":{"m":80},"accounts":[{"authIndex":"1111111111111111","success":1,"failed":0,"tokens":{"m":80}}]}]}\n' "$YD" > "$HIST"
jq '.accounts[0] |= (.success = 2 | .failed = 1 | .tokens.m = 500) | .models[0].total = 540' "$SHIM_BODY_FILE" > "$TMP/usage-before-reset.json"
SHIM_BODY_FILE="$TMP/usage-before-reset.json" run_script --force >/dev/null
OUT="$(SHIM_BODY_FILE="$TMP/usage-reset.json" run_script --force)"
if jq -e '.providers[0].activity[-1].accounts == {
    "1111111111111111": {requests: 4, failed: 2, tokens: {m: 440}},
    "2222222222222222": {requests: 3, failed: 1, tokens: {m: 40}}
}' <<<"$OUT" >/dev/null; then
    pass "same-day intervals sum account activity across a reset"
else
    fail "same-day intervals sum account activity across a reset: $(jq -c '.providers[0].activity' <<<"$OUT")"
fi

echo "=== Test 13d: CLIPROXY_QUOTA_NO_PI_FALLBACK isolates credentials and endpoint from pi config ==="
setup
cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy1.test/v1", "apiKey": "pi-secret-key-1" } }
CFG
OUT="$(CLIPROXY_QUOTA_NO_PI_FALLBACK=1 CLIPROXY_QUOTA_VAULT_CMD="" \
    CLIPROXY_QUOTA_ENDPOINT="https://proxy2.test/v1" CLIPROXY_QUOTA_KEY="instance-key-2" run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "ok" ]; then
    pass "isolated instance with endpoint + literal key succeeds"
else
    fail "isolated instance status: $(jq -r '.status' <<<"$OUT")"
fi
CALL_LINE="$(head -1 "$TMP/shim/calls.log")"
case "$CALL_LINE" in
    *"https://proxy2.test/v0/resource/plugins/pi-bridge/usage"*)
        pass "isolated instance targets proxy 2" ;;
    *)  fail "isolated instance wrong URL: $CALL_LINE" ;;
esac
case "$CALL_LINE" in
    *"Bearer instance-key-2"*)
        pass "isolated instance sends only instance key 2" ;;
    *)  fail "isolated instance missing key 2: $CALL_LINE" ;;
esac
case "$CALL_LINE" in
    *"pi-secret-key-1"*)
        fail "isolated instance leaked pi key 1: $CALL_LINE" ;;
    *)  pass "isolated instance never sends pi key 1" ;;
esac

setup
cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy1.test/v1", "apiKey": "pi-secret-key-1" } }
CFG
OUT="$(CLIPROXY_QUOTA_NO_PI_FALLBACK=1 CLIPROXY_QUOTA_VAULT_CMD="" \
    CLIPROXY_QUOTA_ENDPOINT="https://proxy2.test/v1" run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "no-key" ] && [ ! -s "$TMP/shim/calls.log" ]; then
    pass "isolated instance without key emits no-key without leaking pi key 1"
else
    fail "isolated instance missing-key leak: status=$(jq -r '.status' <<<"$OUT") calls=$(cat "$TMP/shim/calls.log" 2>/dev/null || true)"
fi

setup
cat > "$TMP/pi-config.json" <<'CFG'
{ "proxy": { "endpoint": "https://proxy1.test/v1", "apiKey": "pi-secret-key-1" } }
CFG
OUT="$(CLIPROXY_QUOTA_NO_PI_FALLBACK=1 CLIPROXY_QUOTA_VAULT_CMD="" \
    CLIPROXY_QUOTA_KEY="instance-key-2" run_script)"
if [ "$(jq -r '.status' <<<"$OUT")" = "no-endpoint" ] && [ ! -s "$TMP/shim/calls.log" ]; then
    pass "isolated instance without endpoint emits no-endpoint without falling back to pi proxy 1"
else
    fail "isolated instance missing-endpoint fallback: status=$(jq -r '.status' <<<"$OUT")"
fi

echo "=== Test 14: account priority ranking and cold-start headline ==="
setup
cat > "$TMP/priority-ranking.json" <<'JSON'
{
  "schemaVersion": 1,
  "generatedAt": "2026-08-26T13:28:29Z",
  "cache": { "updatedAt": "2026-08-26T13:28:29Z", "stale": false, "ttlMs": 120000 },
  "accounts": [
    {
      "provider": "acme", "account": "d***@example.com", "authIndex": "low-neg",
      "label": "Fallback", "status": "active", "disabled": false, "unavailable": false,
      "priority": -1, "success": 1, "failed": 0, "lastRequestAt": null, "supported": true,
      "groups": [{ "id": "short", "label": "Short", "remainingFraction": 0.1 }]
    },
    {
      "provider": "acme", "account": "a***@example.com", "authIndex": "unset-first",
      "label": "Default 1", "status": "active", "disabled": false, "unavailable": false,
      "success": 2, "failed": 0, "lastRequestAt": null, "supported": true,
      "groups": [{ "id": "short", "label": "Short", "remainingFraction": 0.2 }]
    },
    {
      "provider": "acme", "account": "b***@example.com", "authIndex": "high-a",
      "label": "Primary A", "status": "active", "disabled": false, "unavailable": false,
      "priority": 10, "success": 3, "failed": 0, "lastRequestAt": null, "supported": true,
      "groups": [{ "id": "short", "label": "Short", "remainingFraction": 0.9 }]
    },
    {
      "provider": "acme", "account": "z***@example.com", "authIndex": "zero-second",
      "label": "Default 2", "status": "active", "disabled": false, "unavailable": false,
      "priority": 0, "success": 4, "failed": 0, "lastRequestAt": null, "supported": true,
      "groups": [{ "id": "short", "label": "Short", "remainingFraction": 0.3 }]
    },
    {
      "provider": "acme", "account": "c***@example.com", "authIndex": "high-b",
      "label": "Primary B", "status": "active", "disabled": false, "unavailable": false,
      "priority": 10, "success": 5, "failed": 0, "lastRequestAt": null, "supported": true,
      "groups": [{ "id": "short", "label": "Short", "remainingFraction": 0.6 }]
    },
    {
      "provider": "acme", "account": "x***@example.com", "authIndex": "top-disabled",
      "label": "Paused Top", "status": "active", "disabled": true, "unavailable": false,
      "priority": 20, "success": 0, "failed": 0, "lastRequestAt": null, "supported": true,
      "groups": [{ "id": "short", "label": "Short", "remainingFraction": 0.5 }]
    }
  ],
  "unsupportedProviders": []
}
JSON
export SHIM_BODY_FILE="$TMP/priority-ranking.json"
OUT="$(run_script)"
if jq -e '[.providers[0].accounts[].authIndex] == ["top-disabled", "high-a", "high-b", "unset-first", "zero-second", "low-neg"]' <<<"$OUT" >/dev/null; then
    pass "accounts stably ranked by descending priority (negative below default/0, ties preserve server order)"
else
    fail "priority account order: $(jq -c '[.providers[0].accounts[].authIndex]' <<<"$OUT")"
fi
if jq -e '[.providers[0].accounts[].priority] == [20, 10, 10, null, 0, -1]' <<<"$OUT" >/dev/null; then
    pass "priority field passed through as number or null"
else
    fail "priority field values: $(jq -c '[.providers[0].accounts[].priority]' <<<"$OUT")"
fi
if jq -e '.providers[0].aggregate == 0.6 and ([.providers[0].accounts[] | select(.headline) | .authIndex] == ["high-b"])' <<<"$OUT" >/dev/null; then
    pass "cold-start headline picks highest-priority live tier and breaks ties by lowest bottleneck"
else
    fail "cold-start headline: $(jq -c '{agg: .providers[0].aggregate, headline: [.providers[0].accounts[] | select(.headline) | .authIndex]}' <<<"$OUT")"
fi

jq '(.accounts[] | select(.authIndex == "low-neg") | .lastRequestAt) = "2026-08-26T13:25:00Z"' \
    "$TMP/priority-ranking.json" > "$TMP/priority-failover.json"
OUT="$(SHIM_BODY_FILE="$TMP/priority-failover.json" run_script --force)"
if jq -e '.providers[0].aggregate == 0.1 and ([.providers[0].accounts[] | select(.headline) | .authIndex] == ["low-neg"]) and (.providers[0].accounts[1].authIndex == "high-a")' <<<"$OUT" >/dev/null; then
    pass "active lastRequestAt still wins headline during failover while accounts remain priority-ranked"
else
    fail "failover headline/order: $(jq -c '{agg: .providers[0].aggregate, headline: [.providers[0].accounts[] | select(.headline) | .authIndex], order: [.providers[0].accounts[].authIndex]}' <<<"$OUT")"
fi

jq '(.accounts[] | select(.authIndex == "low-neg") | .lastRequestAt) = "2026-08-26T13:25:00.002Z"
    | (.accounts[] | select(.authIndex == "high-b") | .lastRequestAt) = "2026-08-26T13:25:00.501Z"' \
    "$TMP/priority-ranking.json" > "$TMP/priority-frac-high-newer.json"
OUT="$(SHIM_BODY_FILE="$TMP/priority-frac-high-newer.json" run_script --force)"
if jq -e '.providers[0].aggregate == 0.6 and ([.providers[0].accounts[] | select(.headline) | .authIndex] == ["high-b"])' <<<"$OUT" >/dev/null; then
    pass "same-second fractional timestamp picks strictly newer higher-priority account"
else
    fail "fractional high-newer headline: $(jq -c '{agg: .providers[0].aggregate, headline: [.providers[0].accounts[] | select(.headline) | .authIndex]}' <<<"$OUT")"
fi

jq '(.accounts[] | select(.authIndex == "high-b") | .lastRequestAt) = "2026-08-26T13:25:00.002Z"
    | (.accounts[] | select(.authIndex == "low-neg") | .lastRequestAt) = "2026-08-26T13:25:00.501Z"' \
    "$TMP/priority-ranking.json" > "$TMP/priority-frac-low-newer.json"
OUT="$(SHIM_BODY_FILE="$TMP/priority-frac-low-newer.json" run_script --force)"
if jq -e '.providers[0].aggregate == 0.1 and ([.providers[0].accounts[] | select(.headline) | .authIndex] == ["low-neg"])' <<<"$OUT" >/dev/null; then
    pass "same-second fractional timestamp picks strictly newer lower-priority account"
else
    fail "fractional low-newer headline: $(jq -c '{agg: .providers[0].aggregate, headline: [.providers[0].accounts[] | select(.headline) | .authIndex]}' <<<"$OUT")"
fi

jq '(.accounts[] | select(.authIndex == "low-neg") | .lastRequestAt) = "2026-08-26T13:25:00.500Z"
    | (.accounts[] | select(.authIndex == "high-b") | .lastRequestAt) = "2026-08-26T13:25:00.500Z"' \
    "$TMP/priority-ranking.json" > "$TMP/priority-exact-tie.json"
OUT="$(SHIM_BODY_FILE="$TMP/priority-exact-tie.json" run_script --force)"
if jq -e '.providers[0].aggregate == 0.6 and ([.providers[0].accounts[] | select(.headline) | .authIndex] == ["high-b"])' <<<"$OUT" >/dev/null; then
    pass "exact-equal timestamp tie breaks in favour of higher priority"
else
    fail "exact timestamp tie headline: $(jq -c '{agg: .providers[0].aggregate, headline: [.providers[0].accounts[] | select(.headline) | .authIndex]}' <<<"$OUT")"
fi
echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
