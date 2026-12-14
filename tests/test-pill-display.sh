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

const plain = value => JSON.parse(JSON.stringify(value));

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
        pillProvider: null,
        quota: { status: 'ok', stale: false },
        dataLive: true,
        nowMs: Date.parse('2026-11-19T12:00:00Z'),
        tr: key => key,
        pluginService: {
            savePluginData(pluginId, key, value) {
                saved[key] = value;
                ctx.pluginData = Object.assign({}, ctx.pluginData, { [key]: value });
            },
            updatePluginVariant(pluginId, variantId, patch) {
                variantUpdates.push({ pluginId, variantId, patch: plain(patch) });
                ctx.variants = ctx.variants.map(v => v.id === variantId ? Object.assign({}, v, patch) : v);
            },
        },
        focusedProvider: '',
        expandedAccounts: {},
        pendingRevealKey: '',
        interactionActive: false,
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
    defineExpr('pinnedQuotasRaw', extractExpr('pinnedQuotasRaw'));
    defineExpr('pinnedSpecs', extractExpr('pinnedSpecs'));
    defineExpr('showAllGroups', extractExpr('showAllGroups'));
    defineExpr('remaining', extractExpr('remaining'));
    defineExpr('accountPalette', extractExpr('accountPalette'));

    for (const fn of [
        'parseList', 'encodePinPart', 'decodePinPart', 'saveInstanceData', 'isPinned', 'togglePin',
        'focusPillTarget', 'formatCountdown', 'providerPillQuotas', 'quotaPillText', 'pillText',
    ])
        vm.runInContext(extractFunction(fn), ctx);

    defineExpr('pillItems', extractBlock('pillItems'));
    defineExpr('pinnedMissing', extractExpr('pinnedMissing'));
    defineExpr('maxPillQuotas', extractExpr('maxPillQuotas'));
    defineExpr('pillDisplay', extractBlock('pillDisplay'));
    defineExpr('visiblePillItems', extractExpr('visiblePillItems'));
    defineExpr('pillOverflowCount', extractExpr('pillOverflowCount'));
    defineExpr('pillTooltip', extractBlock('pillTooltip'));

    return { ctx, saved, variantUpdates };
}

const providerA = {
    provider: 'alpha',
    aggregate: 0.42,
    problem: false,
    aggregateGroups: [
        { id: 'short', label: 'Short', remainingFraction: 0.85, resetTime: '2026-11-19T14:15:00Z' },
        { id: 'long', label: 'Long', remainingFraction: 0.42, resetTime: '2026-11-23T15:00:00Z' },
    ],
    accounts: [
        {
            authIndex: 'auth1',
            account: 'a***@example.com',
            label: 'Primary',
            headline: true,
            groups: [
                { id: 'short', label: 'Short', remainingFraction: 0.85, resetTime: '2026-11-19T14:15:00Z' },
                { id: 'long', label: 'Long', remainingFraction: 0.42, resetTime: '2026-11-23T15:00:00Z' },
            ],
        },
        {
            authIndex: 'auth2',
            account: 'b***@example.com',
            label: 'Backup',
            headline: false,
            groups: [
                { id: 'short', label: 'Short', remainingFraction: 0.6, resetTime: '2026-11-19T13:30:00Z' },
                { id: 'nested/sub', label: 'Nested', remainingFraction: 0.9, resetTime: '' },
            ],
        },
    ],
};

const providerB = {
    provider: 'beta',
    aggregate: 1,
    problem: false,
    aggregateGroups: [
        { id: 'bucket', label: 'Bucket', remainingFraction: 1, resetTime: '2026-11-19T13:00:00Z' },
    ],
    accounts: [
        {
            authIndex: 'b1',
            account: 'c***@example.com',
            label: 'Solo',
            headline: true,
            groups: [
                { id: 'bucket', label: 'Bucket', remainingFraction: 1, resetTime: '2026-11-19T13:00:00Z' },
            ],
        },
    ],
};

const providerGroupless = {
    provider: 'gamma',
    aggregate: null,
    problem: false,
    aggregateGroups: [],
    accounts: [],
};

const providerTroubled = {
    provider: 'delta',
    aggregate: null,
    problem: true,
    aggregateGroups: [],
    accounts: [],
};

test('pinnedQuotas empty follows single focused pillProvider (default behavior)', () => {
    const { ctx } = createHarness({
        visibleProviders: [providerA, providerB],
        pillProvider: providerB,
        pluginData: { pinnedQuotas: '' },
    });
    assert.deepEqual(plain(ctx.pillItems).map(item => ({ provider: item.provider.provider, quotas: item.quotas })), [
        { provider: 'beta', quotas: [{ label: '', fraction: 1, resetTime: '', accountLabel: '', authIndex: '' }] },
    ]);

    ctx.pluginData = { pinnedQuotas: '   ' };
    assert.deepEqual(plain(ctx.pillItems).map(item => item.provider.provider), ['beta']);

    ctx.pillProvider = null;
    ctx.visibleProviders = [];
    assert.deepEqual(plain(ctx.pillItems), []);
});

test('pinnedQuotas "*" selects all visibleProviders in server order and respects showAllGroups', () => {
    const { ctx } = createHarness({
        visibleProviders: [providerA, providerB, providerGroupless],
        pillProvider: providerA,
        pluginData: { pinnedQuotas: ' * ', showAllGroups: false },
    });
    assert.deepEqual(plain(ctx.pillItems).map(item => item.provider.provider), ['alpha', 'beta', 'gamma']);
    assert.equal(ctx.pillItems[0].quotas.length, 1);

    ctx.pluginData = { pinnedQuotas: '*', showAllGroups: true };
    assert.deepEqual(
        plain(ctx.pillItems[0].quotas).map(q => [q.label, q.fraction]),
        [['Short', 0.85], ['Long', 0.42]]
    );
    assert.deepEqual(
        plain(ctx.pillItems[2].quotas),
        [{ label: '', fraction: -1, resetTime: '', accountLabel: '', authIndex: '' }],
        'groupless provider stays -1, never 0%'
    );

    ctx.visibleProviders = [];
    ctx.pillProvider = null;
    assert.deepEqual(plain(ctx.pillItems), []);
});

test('pinnedQuotas resolves provider, provider/group, and provider/authIndex/group with consecutive grouping and order preservation', () => {
    const { ctx } = createHarness({
        visibleProviders: [providerA, providerB, providerGroupless],
        pillProvider: providerA,
        pluginData: {
            pinnedQuotas: 'alpha/short, alpha/auth2/short, beta, alpha/long, alpha/auth2/nested/sub, alpha/short, missing/x, alpha/missing, alpha/noauth/short',
        },
    });
    const items = plain(ctx.pillItems);
    assert.deepEqual(
        items.map(i => i.provider.provider),
        ['alpha', 'beta', 'alpha'],
        'consecutive metrics of the same provider merge; non-consecutive entries preserve user order; duplicates and unknowns are skipped'
    );
    assert.deepEqual(items[0].quotas, [
        { label: 'Short', fraction: 0.85, resetTime: '2026-11-19T14:15:00Z', accountLabel: '', authIndex: '' },
        { label: 'Short', fraction: 0.6, resetTime: '2026-11-19T13:30:00Z', accountLabel: 'Backup', authIndex: 'auth2' },
    ]);
    assert.deepEqual(items[1].quotas, [
        { label: '', fraction: 1, resetTime: '', accountLabel: '', authIndex: '' },
    ]);
    assert.deepEqual(items[2].quotas, [
        { label: 'Long', fraction: 0.42, resetTime: '2026-11-23T15:00:00Z', accountLabel: '', authIndex: '' },
        { label: 'Nested', fraction: 0.9, resetTime: '', accountLabel: 'Backup', authIndex: 'auth2' },
    ]);

    ctx.pluginData = { pinnedQuotas: 'beta/b1/bucket' };
    assert.deepEqual(plain(ctx.pillItems)[0].quotas, [
        { label: 'Bucket', fraction: 1, resetTime: '2026-11-19T13:00:00Z', accountLabel: 'Solo', authIndex: 'b1' },
    ]);
});

test('encodePinPart/decodePinPart keep 2-part aggregate group ids containing "/" or "," unambiguous', () => {
    const providerWithSlashGroup = {
        provider: 'alpha',
        aggregate: 0.77,
        problem: false,
        aggregateGroups: [
            { id: 'nested/sub', label: 'Nested Headline', remainingFraction: 0.77, resetTime: '' },
            { id: 'a,b%c', label: 'Special', remainingFraction: 0.55, resetTime: '' },
        ],
        accounts: [
            {
                authIndex: 'nested',
                account: 'trap***@example.com',
                label: 'Trap Account',
                headline: false,
                groups: [
                    { id: 'sub', label: 'Trap Sub', remainingFraction: 0.11, resetTime: '' },
                ],
            },
        ],
    };
    const { ctx } = createHarness({
        visibleProviders: [providerWithSlashGroup],
        pillProvider: providerWithSlashGroup,
    });

    assert.equal(ctx.encodePinPart('plain'), 'plain');
    assert.equal(ctx.encodePinPart('nested/sub'), 'nested%2Fsub');
    assert.equal(ctx.encodePinPart('a,b%c'), 'a%2Cb%25c');
    assert.equal(ctx.decodePinPart(ctx.encodePinPart('a%2Fb/c,d%25e')), 'a%2Fb/c,d%25e');

    ctx.pluginData = { pinnedQuotas: 'alpha/nested%2Fsub, alpha/a%2Cb%25c' };
    assert.deepEqual(plain(ctx.pillItems)[0].quotas, [
        { label: 'Nested Headline', fraction: 0.77, resetTime: '', accountLabel: '', authIndex: '' },
        { label: 'Special', fraction: 0.55, resetTime: '', accountLabel: '', authIndex: '' },
    ], 'encoded 2-part group id containing "/" resolves as aggregate group, never as account "nested"');
});

test('missing pins show unavailable dash and tooltip instead of substituting unrelated focused provider', () => {
    const { ctx } = createHarness({
        visibleProviders: [providerA, providerB],
        pillProvider: providerB,
        pluginData: { pinnedQuotas: 'unknown-one, alpha/no-such-group, alpha/badauth/short' },
    });
    assert.deepEqual(plain(ctx.pillItems), []);
    assert.equal(ctx.pinnedMissing, true);
    assert.equal(ctx.pillText('%'), '\u2014');
    assert.equal(ctx.pillTooltip, 'pinned quota unavailable: unknown-one, alpha/no-such-group, alpha/badauth/short');

    ctx.dataLive = false;
    assert.equal(ctx.pillText('%'), '\u2014?');
    assert.equal(ctx.pillTooltip, 'pinned quota unavailable: unknown-one, alpha/no-such-group, alpha/badauth/short · stale');

    ctx.pillProvider = null;
    ctx.visibleProviders = [];
    assert.deepEqual(plain(ctx.pillItems), []);
    assert.equal(ctx.pinnedMissing, false);
});

test('pillDisplay caps rendered rings at maxPillQuotas (8) with overflow count while pillTooltip keeps all items', () => {
    const manyGroups = [];
    for (let i = 1; i <= 10; i++)
        manyGroups.push({ id: `g${i}`, label: `G${i}`, remainingFraction: i / 10, resetTime: '' });
    const providerMany = {
        provider: 'alpha',
        aggregate: 0.1,
        problem: false,
        aggregateGroups: manyGroups,
        accounts: [],
    };
    const { ctx } = createHarness({
        visibleProviders: [providerMany, providerB],
        pillProvider: providerMany,
        pluginData: { pinnedQuotas: '*', showAllGroups: true },
    });
    assert.equal(ctx.maxPillQuotas, 8);
    const renderedCount = plain(ctx.visiblePillItems).reduce((n, item) => n + item.quotas.length, 0);
    assert.equal(renderedCount, 8);
    assert.equal(ctx.pillOverflowCount, 3, '10 groups on alpha + 1 on beta = 11 total -> 8 shown, +3 overflow');
    assert.ok(ctx.pillTooltip.includes('G10 100%'), 'tooltip still includes overflowed groups');
    assert.ok(ctx.pillTooltip.includes('beta: Bucket 100%'), 'tooltip still includes overflowed providers');
});

test('togglePin and isPinned handle empty, multi-pin, unpin, and switching from "*"', () => {
    const { ctx } = createHarness({
        visibleProviders: [providerA, providerB],
        pillProvider: providerA,
        pluginData: { pinnedQuotas: '' },
    });

    assert.equal(ctx.isPinned('alpha/short'), false);
    ctx.togglePin('alpha/short');
    assert.equal(ctx.pluginData.pinnedQuotas, 'alpha/short');
    assert.equal(ctx.isPinned('alpha/short'), true);

    ctx.togglePin('beta');
    assert.equal(ctx.pluginData.pinnedQuotas, 'alpha/short, beta');
    assert.equal(ctx.isPinned('beta'), true);

    ctx.togglePin('alpha/short');
    assert.equal(ctx.pluginData.pinnedQuotas, 'beta');
    assert.equal(ctx.isPinned('alpha/short'), false);

    ctx.togglePin('beta');
    assert.equal(ctx.pluginData.pinnedQuotas, '');

    ctx.pluginData = { pinnedQuotas: '*' };
    assert.equal(ctx.isPinned('alpha'), false, 'wildcard does not mark individual specs as pinned');
    ctx.togglePin('alpha/long');
    assert.equal(ctx.pluginData.pinnedQuotas, 'alpha/long', 'clicking a pin while "*" switches straight to pinning that spec');
    assert.equal(ctx.isPinned('alpha/long'), true);
});

test('showAllGroups toggles between aggregate and per-group quotas for focused and provider-level pins without inverting remainingFraction', () => {
    const { ctx } = createHarness({
        visibleProviders: [providerA, providerB, providerGroupless],
        pillProvider: providerA,
        pluginData: { pinnedQuotas: 'alpha, beta', showAllGroups: false },
    });

    assert.deepEqual(
        plain(ctx.providerPillQuotas(providerA)),
        [{ label: '', fraction: 0.42, resetTime: '', accountLabel: '', authIndex: '' }]
    );
    assert.deepEqual(
        plain(ctx.providerPillQuotas(providerB)),
        [{ label: '', fraction: 1, resetTime: '', accountLabel: '', authIndex: '' }],
        'full remaining aggregate stays 1 (never inverted to 0)'
    );

    ctx.pluginData = { pinnedQuotas: 'alpha, beta', showAllGroups: true };
    assert.deepEqual(plain(ctx.pillItems[0].quotas), [
        { label: 'Short', fraction: 0.85, resetTime: '2026-11-19T14:15:00Z', accountLabel: '', authIndex: '' },
        { label: 'Long', fraction: 0.42, resetTime: '2026-11-23T15:00:00Z', accountLabel: '', authIndex: '' },
    ]);
    assert.deepEqual(plain(ctx.pillItems[1].quotas), [
        { label: 'Bucket', fraction: 1, resetTime: '2026-11-19T13:00:00Z', accountLabel: '', authIndex: '' },
    ]);
    assert.deepEqual(
        plain(ctx.providerPillQuotas(providerGroupless)),
        [{ label: '', fraction: -1, resetTime: '', accountLabel: '', authIndex: '' }]
    );
});

test('quotaPillText formats live, stale, loading, full, zero, and missing fractions', () => {
    const { ctx } = createHarness({ quota: { status: 'ok' }, dataLive: true });
    assert.equal(ctx.quotaPillText(1, '%'), '100%');
    assert.equal(ctx.quotaPillText(0, '%'), '0%');
    assert.equal(ctx.quotaPillText(0.42, '%'), '42%');
    assert.equal(ctx.quotaPillText(-1, '%'), '\u2014');

    ctx.dataLive = false;
    assert.equal(ctx.quotaPillText(0.42, '%'), '42%?');
    assert.equal(ctx.quotaPillText(-1, '%'), '\u2014?');

    ctx.quota = null;
    assert.equal(ctx.quotaPillText(0.42, '%'), '…');
});

test('pillTooltip preserves default single-provider text and formats pinned groups, account labels, instances, and staleness', () => {
    const { ctx } = createHarness({
        visibleProviders: [providerA, providerB, providerGroupless, providerTroubled],
        pillProvider: providerA,
        pluginData: { pinnedQuotas: '', showAllGroups: false },
    });
    assert.equal(ctx.pillTooltip, 'alpha: 42% remaining');

    ctx.pluginData = { pinnedQuotas: '', showAllGroups: true };
    assert.equal(
        ctx.pillTooltip,
        'alpha: Short 85% (resets in 2h 15m) · Long 42% (resets in 4d 3h)'
    );

    ctx.pluginData = { pinnedQuotas: 'alpha/short, alpha/auth2/short', showAllGroups: false };
    assert.equal(
        ctx.pillTooltip,
        'alpha: Short 85% (resets in 2h 15m) · Backup Short 60% (resets in 1h 30m)'
    );

    ctx.pluginData = { pinnedQuotas: 'alpha, beta, gamma, delta', showAllGroups: false };
    assert.equal(
        ctx.pillTooltip,
        'alpha: 42% remaining\nbeta: 100% remaining\ngamma: no quota reported\ndelta: no account is serving'
    );

    ctx.dataLive = false;
    assert.equal(
        ctx.pillTooltip,
        'alpha: 42% remaining\nbeta: 100% remaining\ngamma: no quota reported\ndelta: no account is serving\nstale'
    );

    ctx.variantId = 'variant_work';
    ctx.variants = [{
        id: 'variant_work',
        name: 'Work',
        pinnedQuotas: 'alpha/short, alpha/auth2/short, gamma',
        showAllGroups: false,
    }];
    ctx.dataLive = true;
    assert.equal(
        ctx.pillTooltip,
        'Work\nalpha: Short 85% (resets in 2h 15m) · Backup Short 60% (resets in 1h 30m)\ngamma: no quota reported'
    );

    ctx.dataLive = false;
    assert.equal(
        ctx.pillTooltip,
        'Work · stale\nalpha: Short 85% (resets in 2h 15m) · Backup Short 60% (resets in 1h 30m)\ngamma: no quota reported'
    );
});

test('focusPillTarget switches provider, expands pinned account, and keeps open popout open on target change', () => {
    const { ctx } = createHarness({
        visibleProviders: [providerA, providerB],
        pillProvider: providerA,
        focusedProvider: 'alpha',
        interactionActive: false,
    });

    assert.equal(ctx.focusPillTarget('beta', ''), false, 'closed popout lets click propagate to open popout');
    assert.equal(ctx.focusedProvider, 'beta');
    assert.equal(ctx.pluginData.focusedProvider, 'beta');
    assert.equal(ctx.pendingRevealKey, '');

    ctx.pillProvider = providerB;
    ctx.interactionActive = true;
    assert.equal(ctx.focusPillTarget('alpha', 'auth2'), true, 'open popout switches target without closing');
    assert.equal(ctx.focusedProvider, 'alpha');
    assert.equal(ctx.expandedAccounts.auth2, true, 'account-specific pin expands that account card');
    assert.equal(ctx.pendingRevealKey, 'account:auth2', 'account-specific pin queues scroll-into-view');

    ctx.pillProvider = providerA;
    assert.equal(ctx.focusPillTarget('alpha', 'auth2'), false, 'clicking the already-focused expanded target lets popout close');
    assert.equal(ctx.pendingRevealKey, '');
    assert.equal(ctx.focusPillTarget('missing', ''), false);
});

test('QML exposes pinnedQuotas, showAllGroups, provider tab pin, multiline tooltips, accessibility, and pill bounds', () => {
    assert.ok(settingsSource.includes('settingKey: "pinnedQuotas"'));
    assert.ok(settingsSource.includes('settingKey: "showAllGroups"'));
    assert.ok(settingsSource.includes('pinnedQuotas: instancePinnedQuotasField.text'));
    assert.ok(settingsSource.includes('showAllGroups: formShowAllGroups'));

    assert.ok(widgetSource.includes('id: tabPin'));
    assert.ok(widgetSource.includes('name: "push_pin"'));
    assert.ok(widgetSource.includes('signal pinToggled(string spec)'));
    assert.ok(widgetSource.includes('root.encodePinPart(root.pillProvider.provider) + "/" + root.encodePinPart(modelData.id)'));
    assert.ok(widgetSource.includes('root.encodePinPart(root.pillProvider.provider) + "/" + root.encodePinPart(accountCard.modelData.authIndex) + "/" + root.encodePinPart(modelData.id)'));
    assert.ok(widgetSource.includes('root.focusPillTarget('));
    assert.ok(widgetSource.includes('multiline: true'), 'bar pill tooltips must enable multiline');
    assert.ok(widgetSource.includes('Qt.Key_P'), 'provider tab supports keyboard pin toggle');
    assert.ok(widgetSource.includes('function revealPending()'), 'popout scrolls expanded pinned account into view');
    assert.ok(widgetSource.includes('onRevealed: item => popoutRoot.reveal(item)'), 'QuotaRow keyboard focus scrolls into view');
    assert.ok(widgetSource.includes('model: root.visiblePillItems'), 'bar pill uses capped visiblePillItems');
    assert.ok(widgetSource.includes('width: Math.min(implicitWidth, 96)'), 'horizontal pill constrains instanceName width');
});
NODE
