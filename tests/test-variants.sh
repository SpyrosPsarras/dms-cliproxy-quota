#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
node - "$ROOT/CliproxyQuotaWidget.qml" "$ROOT/CliproxyQuotaSettings.qml" <<'NODE'
const fs = require('fs');
const vm = require('vm');
const assert = require('node:assert/strict');
const test = require('node:test');

const widgetSource = fs.readFileSync(process.argv[2], 'utf8');
const settingsSource = fs.readFileSync(process.argv[3], 'utf8');

function extractExpr(name) {
    const match = widgetSource.match(new RegExp(`^    (?:readonly )?property (?:var|bool|string|int|real) ${name}: (.+)$`, 'm'));
    assert.ok(match, `${name} property binding is missing`);
    return match[1];
}

function extractBlock(name) {
    const match = widgetSource.match(new RegExp(`^    readonly property (?:var|bool|string|int) ${name}: \\{([\\s\\S]*?)\\n    \\}`, 'm'));
    assert.ok(match, `${name} block binding is missing`);
    return `(function() {${match[1]}})()`;
}

function extractFunction(name) {
    const match = widgetSource.match(new RegExp(`^    function ${name}\\([^\\n]*\\) \\{[\\s\\S]*?\\n    \\}`, 'm'));
    assert.ok(match, `${name} function is missing`);
    return match[0];
}

function createHarness(initial = {}) {
    const saved = {};
    const variantUpdates = [];
    const ctx = vm.createContext({
        variantId: null,
        variantData: null,
        variants: [],
        variantsLoaded: false,
        pluginData: {},
        visibleProviders: [],
        focusedProvider: '',
        activeProvider: '',
        interactionActive: false,
        quota: null,
        lastGood: null,
        shown: null,
        forceFetch: false,
        quotaProcess: { running: false },
        pillProvider: null,
        remaining: -1,
        dataLive: false,
        nowMs: Date.parse('2026-11-19T12:00:00Z'),
        tr: key => key,
        ago: () => '',
        pluginService: {
            savePluginData(pluginId, key, value) {
                saved[key] = value;
            },
            updatePluginVariant(pluginId, variantId, patch) {
                variantUpdates.push({ pluginId, variantId, patch: JSON.parse(JSON.stringify(patch)) });
            },
        },
        ...initial,
    });

    const defineExpr = (name, code) => Object.defineProperty(ctx, name, {
        get: () => vm.runInContext(code, ctx),
        configurable: true,
    });

    defineExpr('activeVariantId', extractExpr('activeVariantId'));
    defineExpr('variantMissing', extractBlock('variantMissing'));
    defineExpr('effectiveConfig', extractBlock('effectiveConfig'));
    defineExpr('instanceName', extractExpr('instanceName'));
    defineExpr('showInstanceLabel', extractExpr('showInstanceLabel'));
    defineExpr('pinnedQuotasRaw', extractExpr('pinnedQuotasRaw'));
    defineExpr('pinnedSpecs', extractExpr('pinnedSpecs'));
    defineExpr('showAllGroups', extractExpr('showAllGroups'));
    defineExpr('refreshInterval', extractExpr('refreshInterval'));
    defineExpr('scriptEnvironment', extractBlock('scriptEnvironment'));
    defineExpr('accountPalette', extractExpr('accountPalette'));

    for (const fn of ['parseList', 'encodePinPart', 'decodePinPart', 'formatCountdown', 'saveInstanceData', 'toggleTracking', 'isPinned', 'togglePin', 'focusPage', 'followActiveProvider', 'providerPillQuotas', 'pillText'])
        vm.runInContext(extractFunction(fn), ctx);

    defineExpr('pillItems', extractBlock('pillItems'));
    defineExpr('pinnedMissing', extractExpr('pinnedMissing'));
    defineExpr('pillTooltip', extractBlock('pillTooltip'));
    defineExpr('statusText', extractBlock('statusText'));
    defineExpr('untrackedProviders', extractExpr('untrackedProviders'));

    return { ctx, saved, variantUpdates };
}

test('default mode resolves pluginData and leaves instanceName empty', () => {
    const { ctx } = createHarness({
        variantId: null,
        pluginData: {
            name: 'Ignored',
            endpointOverride: 'https://default.example.com',
            vaultCommand: 'secret-tool lookup Title default',
            refreshInterval: 5,
            showInstanceLabel: true,
        },
    });
    assert.equal(ctx.activeVariantId, '');
    assert.equal(ctx.effectiveConfig.endpointOverride, 'https://default.example.com');
    assert.equal(ctx.instanceName, '');
    assert.equal(ctx.refreshInterval, 300000);
    assert.deepEqual(JSON.parse(JSON.stringify(ctx.scriptEnvironment)), {
        CLIPROXY_QUOTA_VAULT_CMD: 'secret-tool lookup Title default',
        CLIPROXY_QUOTA_ENDPOINT: 'https://default.example.com',
    });
    assert.equal('CLIPROXY_QUOTA_NO_PI_FALLBACK' in ctx.scriptEnvironment, false, 'default mode keeps pi fallback enabled');

    ctx.pluginData = { endpointOverride: 'https://default.example.com' };
    assert.equal('CLIPROXY_QUOTA_VAULT_CMD' in ctx.scriptEnvironment, false, 'default mode with omitted vaultCommand lets get-quota use its default');
});

test('variant mode resolves reactively from variants before falling back to variantData', () => {
    const { ctx } = createHarness({
        variantId: 'variant_1',
        variantData: {
            id: 'variant_1',
            name: 'Stale Name',
            endpointOverride: 'https://old.example.com',
        },
        variants: [
            {
                id: 'variant_2',
                name: 'Other',
                endpointOverride: 'https://other.example.com',
            },
            {
                id: 'variant_1',
                name: '  Work  ',
                endpointOverride: 'https://work.example.com',
                vaultCommand: '',
                literalKey: 'k-work',
                untrackedProviders: 'alpha, beta',
                refreshInterval: 4,
                showInstanceLabel: true,
            },
        ],
    });
    assert.equal(ctx.activeVariantId, 'variant_1');
    assert.equal(ctx.instanceName, 'Work');
    assert.equal(ctx.showInstanceLabel, true);
    assert.equal(ctx.refreshInterval, 240000);
    assert.deepEqual(Array.from(ctx.untrackedProviders), ['alpha', 'beta']);
    assert.deepEqual(JSON.parse(JSON.stringify(ctx.scriptEnvironment)), {
        CLIPROXY_QUOTA_NO_PI_FALLBACK: '1',
        CLIPROXY_QUOTA_VAULT_CMD: '',
        CLIPROXY_QUOTA_ENDPOINT: 'https://work.example.com',
        CLIPROXY_QUOTA_KEY: 'k-work',
    });

    ctx.variants = { 0: { id: 'variant_1', name: 'QVariantList Work' }, length: 1 };
    assert.equal(ctx.instanceName, 'QVariantList Work', 'handles Qt QVariantList-like array objects where Array.isArray is false');
    assert.deepEqual(JSON.parse(JSON.stringify(ctx.scriptEnvironment)), {
        CLIPROXY_QUOTA_NO_PI_FALLBACK: '1',
        CLIPROXY_QUOTA_VAULT_CMD: '',
    }, 'named variant with omitted vaultCommand explicitly skips vault and pi fallback');

    ctx.variants = [];
    ctx.variantsLoaded = false;
    assert.equal(ctx.variantMissing, false);
    assert.equal(ctx.instanceName, 'Stale Name', 'falls back to variantData before variants list has loaded');
    assert.equal(ctx.effectiveConfig.endpointOverride, 'https://old.example.com');
    assert.deepEqual(JSON.parse(JSON.stringify(ctx.scriptEnvironment)), {
        CLIPROXY_QUOTA_NO_PI_FALLBACK: '1',
        CLIPROXY_QUOTA_VAULT_CMD: '',
        CLIPROXY_QUOTA_ENDPOINT: 'https://old.example.com',
    });
});

test('deleted variant stops using stale variantData and shows instance removed', () => {
    const { ctx } = createHarness({
        variantId: 'variant_deleted',
        variantData: {
            id: 'variant_deleted',
            name: 'Deleted Proxy',
            endpointOverride: 'https://stale.example.com',
            literalKey: 'stale-key',
        },
        variants: [{ id: 'variant_other', name: 'Other' }],
        variantsLoaded: true,
        quota: null,
        pillProvider: null,
    });
    assert.equal(ctx.variantMissing, true);
    assert.deepEqual(JSON.parse(JSON.stringify(ctx.effectiveConfig)), {});
    assert.equal(ctx.instanceName, '');
    assert.equal(ctx.pillTooltip, 'instance removed');
    assert.equal(ctx.statusText, 'instance removed');
    assert.equal(ctx.pillText('%'), '\u2014');
    assert.deepEqual(JSON.parse(JSON.stringify(ctx.scriptEnvironment)), {
        CLIPROXY_QUOTA_NO_PI_FALLBACK: '1',
        CLIPROXY_QUOTA_VAULT_CMD: '',
    });
});

test('refreshInterval falls back from variant to pluginData to default 2 minutes', () => {
    const { ctx } = createHarness({
        variantId: 'variant_1',
        variants: [{ id: 'variant_1', name: 'Work' }],
        pluginData: { refreshInterval: 7 },
    });
    assert.equal(ctx.refreshInterval, 420000);
    ctx.pluginData = {};
    assert.equal(ctx.refreshInterval, 120000);
});

test('runtime state persists to savePluginData in default mode and updatePluginVariant in variant mode', () => {
    const providers = [
        { provider: 'alpha', lastRequestEpoch: 100 },
        { provider: 'beta', lastRequestEpoch: 200 },
    ];

    const def = createHarness({
        variantId: null,
        pluginData: { untrackedProviders: '' },
        visibleProviders: providers,
        activeProvider: 'alpha',
        focusedProvider: 'alpha',
    });
    def.ctx.focusPage(1);
    def.ctx.toggleTracking('alpha');
    def.ctx.togglePin('alpha/short');
    def.ctx.followActiveProvider();
    assert.equal(def.variantUpdates.length, 0);
    assert.deepEqual(def.saved, {
        focusedProvider: 'beta',
        untrackedProviders: 'alpha',
        pinnedQuotas: 'alpha/short',
        activeProvider: 'beta',
    });

    const variant = createHarness({
        variantId: 'variant_9',
        variants: [{ id: 'variant_9', name: 'Work', untrackedProviders: 'alpha', pinnedQuotas: 'alpha' }],
        visibleProviders: providers,
        activeProvider: 'alpha',
        focusedProvider: 'alpha',
    });
    variant.ctx.focusPage(1);
    variant.ctx.toggleTracking('alpha');
    variant.ctx.togglePin('alpha');
    variant.ctx.followActiveProvider();
    assert.deepEqual(variant.saved, {});
    assert.deepEqual(variant.variantUpdates, [
        { pluginId: 'cliproxyQuota', variantId: 'variant_9', patch: { focusedProvider: 'beta' } },
        { pluginId: 'cliproxyQuota', variantId: 'variant_9', patch: { untrackedProviders: '' } },
        { pluginId: 'cliproxyQuota', variantId: 'variant_9', patch: { pinnedQuotas: '' } },
        { pluginId: 'cliproxyQuota', variantId: 'variant_9', patch: { activeProvider: 'beta', focusedProvider: 'beta' } },
    ]);
});

test('pillTooltip prefixes instanceName only for named variants', () => {
    const { ctx } = createHarness({
        variantId: null,
        quota: { status: 'ok' },
        pillProvider: { provider: 'alpha', aggregate: 0.82, problem: false },
        remaining: 0.82,
        dataLive: true,
    });
    assert.equal(ctx.pillTooltip, 'alpha: 82% remaining');

    ctx.variantId = 'variant_1';
    ctx.variants = [{ id: 'variant_1', name: 'Work' }];
    assert.equal(ctx.pillTooltip, 'Work · alpha: 82% remaining');

    ctx.dataLive = false;
    assert.equal(ctx.pillTooltip, 'Work · alpha: 82% remaining · stale');

    ctx.pillProvider = null;
    ctx.quota = null;
    assert.equal(ctx.pillTooltip, 'Work · Loading…');

    ctx.quota = { status: 'no-key' };
    assert.equal(ctx.pillTooltip, 'Work · no data');
});

test('CliproxyQuotaSettings.qml wires variant management APIs and form state sync', () => {
    for (const api of ['createVariant(', 'updateVariant(', 'removeVariant('])
        assert.ok(settingsSource.includes(api), `settings must call ${api}`);
    assert.ok(settingsSource.includes('id: instanceRefreshSlider'), 'instance slider must have an id for imperative sync');
    assert.ok(settingsSource.includes('instanceRefreshSlider.value = formRefreshInterval'), 'slider must resync on reset/edit');
    assert.ok(settingsSource.includes('instanceKeyField.passwordVisible = false'), 'password visibility must reset on reset/edit');
    assert.ok(settingsSource.includes('instanceVaultField.text = ""'), 'new named instances default to empty vault command');
    assert.ok(widgetSource.includes('running: !root.variantMissing'), 'poll timer must stop when variant is removed');
});
NODE
