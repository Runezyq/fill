import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash, randomUUID } from 'node:crypto';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join } from 'node:path';
import { test } from 'node:test';
import {
  createAccountHelper,
  exportFillStatusToHome,
  formatStatusText,
  subscriptionDisplay,
  extractAntigravityIdentity,
  parseCodexCredentialStoreMode,
  parseCodexRateLimitResponse,
  saltedFingerprint
} from './fill-account-helper.mjs';

function makeAuth(accountId, ownerId, refreshIso, refreshToken) {
  return JSON.stringify({
    OPENAI_API_KEY: null,
    auth_mode: 'chatgpt',
    last_refresh: refreshIso,
    tokens: {
      access_token: 'tok-access',
      account_id: accountId,
      id_token: 'tok-id',
      login_owner_id: ownerId,
      refresh_token: refreshToken
    }
  });
}

test('saltedFingerprint produces stable 8-hex HMAC and parses live Codex rate limits', () => {
  const salt = Buffer.alloc(32, 0xab);
  const fp1 = saltedFingerprint(salt, 'codex', 'acct-1:owner-1');
  const fp2 = saltedFingerprint(salt, 'codex', 'acct-1:owner-1');
  const fp3 = saltedFingerprint(salt, 'codex', 'acct-2:owner-2');
  assert.equal(fp1, fp2);
  assert.notEqual(fp1, fp3);
  assert.match(fp1, /^[a-f0-9]{8}$/);
  assert.equal(extractAntigravityIdentity('Signed in as demo@example.com (Google OAuth).'), 'demo@example.com');

  const parsed = parseCodexRateLimitResponse({
    rateLimits: {
      primary: { usedPercent: 30, windowDurationMins: 300, resetsAt: 1800003600 },
      secondary: { usedPercent: 15, windowDurationMins: 10080, resetsAt: 1800500000 }
    }
  }, 1800000000000);
  assert.equal(parsed.fiveHour.remainingPercent, 70);
  assert.equal(parsed.weekly.remainingPercent, 85);
});

test('Isolated loginAddCodex adds second account without disturbing active login & fetches per-account live quotas', async () => {
  const root = mkdtempSync(join(tmpdir(), 'tf-account-helper-'));
  try {
    const stateDir = join(root, 'state');
    const codexHome = join(root, 'codex');
    const vaultDir = join(root, 'vault');
    mkdirSync(codexHome, { recursive: true });
    const reqPath = join(stateDir, 'account-helper-requests.json');

    let busyCLI = 0;
    let desktopRunning = false;
    let quitCalls = [];
    let launchCalls = [];
    let loginStatusCode = 0;

    const helper = createAccountHelper(stateDir, {
      home: root,
      codexHome,
      vaultDir,
      environment: {},
      systemConfigDir: join(root, 'system'),
      postSwitchVerifyDelayMs: 0,
      excludeBackup: () => {},
      findBinary: cmd => (cmd === 'codex' ? '/fake/codex' : '/fake/agy'),
      detectProcesses: async () => ({
        codexDesktopRunning: desktopRunning,
        codexActiveCLI: busyCLI,
        antigravityDesktopRunning: false,
        antigravityActiveCLI: 0
      }),
      quitApp: async app => { quitCalls.push(app); return true; },
      launchApp: async app => { launchCalls.push(app); },
      queryCodexQuota: async (_bin, homeDir) => {
        const auth = JSON.parse(readFileSync(join(homeDir, 'auth.json'), 'utf8'));
        const isA = auth.tokens.account_id === 'acct-A';
        return {
          fiveHour: { remainingPercent: isA ? 34 : 92, resetsAt: '2026-12-16T15:00:00.000Z', observedAt: '2026-12-16T12:00:00.000Z' },
          weekly: { remainingPercent: isA ? 76 : 64, resetsAt: '2026-12-20T12:00:00.000Z', observedAt: '2026-12-16T12:00:00.000Z' },
          updatedAt: '2026-12-16T12:00:00.000Z'
        };
      },
      runCommand: async (cmd, args, opts) => {
        if (cmd === '/fake/codex' && args[0] === 'login' && args.length === 1) {
          // Simulated browser login writes new account B into isolated CODEX_HOME
          writeFileSync(join(opts.env.CODEX_HOME, 'auth.json'), makeAuth('acct-B', 'owner-B', '2026-12-16T11:00:00Z', 'ref-B-1'), { mode: 0o600 });
          return { code: 0, stdout: 'Logged in', stderr: '' };
        }
        if (cmd === '/fake/codex' && args[0] === 'login' && args[1] === 'status') {
          return { code: loginStatusCode, stdout: 'Logged in using ChatGPT', stderr: '' };
        }
        if (cmd === '/fake/agy' && args[0] === 'login' && args[1] === '--status') {
          return { code: 0, stdout: 'Signed in as user-a@example.com (Google OAuth).', stderr: '' };
        }
        return { code: 0, stdout: '', stderr: '' };
      }
    });

    // Active login is Account A.
    writeFileSync(join(codexHome, 'auth.json'), makeAuth('acct-A', 'owner-A', '2026-12-16T10:00:00Z', 'ref-A-1'), { mode: 0o600 });
    await helper.probeAll({ autoCaptureCodex: true, refreshQuotas: true });
    const fpA = helper.getStatus().codexActiveFingerprint;
    assert.equal(helper.getStatus().codexAccountQuotas[fpA].fiveHour.remainingPercent, 34);

    // Add Account B via isolated loginAddCodex — active ~/.codex/auth.json must remain Account A!
    const reqAdd = '22222222-2222-4222-8222-222222222222';
    writeFileSync(reqPath, JSON.stringify({
      version: 1,
      allowCodexQuickSwitch: true,
      requests: [{ id: reqAdd, action: 'loginAddCodex', createdAt: Date.now() / 1000 - 1, expiresAt: Date.now() / 1000 + 60 }]
    }));
    await helper.drain();
    const stAfterAdd = helper.getStatus();
    const fpB = stAfterAdd.receipts[reqAdd].fingerprint;
    assert.equal(stAfterAdd.receipts[reqAdd].state, 'succeeded');
    assert.notEqual(fpA, fpB);
    assert.equal(stAfterAdd.codexActiveFingerprint, fpA); // Active account untouched!
    assert.equal(stAfterAdd.codexAccountQuotas[fpA].fiveHour.remainingPercent, 34);
    assert.equal(stAfterAdd.codexAccountQuotas[fpB].fiveHour.remainingPercent, 92);
    assert.equal(statSync(vaultDir).mode & 0o777, 0o700);

    // Switch to Account B with confirmAndRestartApp when no CLI task busy -> restarts desktop & swaps cleanly.
    desktopRunning = true;
    const reqSwitch = '55555555-5555-4555-8555-555555555555';
    writeFileSync(reqPath, JSON.stringify({
      version: 1,
      allowCodexQuickSwitch: true,
      requests: [{
        id: reqSwitch, action: 'switchCodex', targetFingerprint: fpB, policy: 'confirmAndRestartApp', forceInterrupt: false,
        createdAt: Date.now() / 1000 - 1, expiresAt: Date.now() / 1000 + 60
      }]
    }));
    await helper.drain();
    assert.equal(helper.getStatus().receipts[reqSwitch].state, 'succeeded');
    assert.equal(helper.getStatus().codexActiveFingerprint, fpB);
    assert.deepEqual(quitCalls, ['ChatGPT']);
    assert.deepEqual(launchCalls, ['ChatGPT']);

    // Busy task with blockWhenBusy -> must block.
    busyCLI = 1;
    const reqBlock = '33333333-3333-4333-8333-333333333333';
    writeFileSync(reqPath, JSON.stringify({
      version: 1,
      allowCodexQuickSwitch: true,
      requests: [{
        id: reqBlock, action: 'switchCodex', targetFingerprint: fpA, policy: 'blockWhenBusy',
        createdAt: Date.now() / 1000 - 1, expiresAt: Date.now() / 1000 + 60
      }]
    }));
    await helper.drain();
    assert.equal(helper.getStatus().receipts[reqBlock].state, 'blocked_busy');

    // Failed post-switch status check -> must auto-rollback to B.
    busyCLI = 0;
    loginStatusCode = 1;
    const reqFail = '66666666-6666-4666-8666-666666666666';
    writeFileSync(reqPath, JSON.stringify({
      version: 1,
      allowCodexQuickSwitch: true,
      requests: [{
        id: reqFail, action: 'switchCodex', targetFingerprint: fpA, policy: 'cliOnlyNoAppRestart',
        createdAt: Date.now() / 1000 - 1, expiresAt: Date.now() / 1000 + 60
      }]
    }));
    await helper.drain();
    assert.equal(helper.getStatus().receipts[reqFail].state, 'failed');
    assert.equal(JSON.parse(readFileSync(join(codexHome, 'auth.json'), 'utf8')).tokens.account_id, 'acct-B');

    writeFileSync(join(codexHome, 'config.toml'), 'cli_auth_credentials_store = "keyring"\n');
    assert.equal(parseCodexCredentialStoreMode(codexHome), 'keyring');
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test('Antigravity login & switch refreshes live usage pools and restarts app', async () => {
  const root = mkdtempSync(join(tmpdir(), 'tf-agy-helper-'));
  try {
    const stateDir = join(root, 'state');
    const codexHome = join(root, 'codex');
    const vaultDir = join(root, 'vault');
    mkdirSync(codexHome, { recursive: true });
    const reqPath = join(stateDir, 'account-helper-requests.json');

    const calls = [];
    let currentUser = 'first@example.com';

    const helper = createAccountHelper(stateDir, {
      home: root,
      codexHome,
      vaultDir,
      environment: {},
      systemConfigDir: join(root, 'system'),
      postSwitchVerifyDelayMs: 0,
      excludeBackup: () => {},
      findBinary: cmd => (cmd === 'agy' ? '/fake/agy' : null),
      detectProcesses: async () => ({
        codexDesktopRunning: false,
        codexActiveCLI: 0,
        antigravityDesktopRunning: true,
        antigravityActiveCLI: 0
      }),
      quitApp: async app => { calls.push(`quit:${app}`); return true; },
      launchApp: async app => { calls.push(`launch:${app}`); },
      runCommand: async (cmd, args) => {
        calls.push(`${cmd} ${args.join(' ')}`);
        if (args[0] === 'login' && args[1] === '--status') {
          return { code: 0, stdout: `Signed in as ${currentUser} (Google OAuth).`, stderr: '' };
        }
        if (args[0] === 'login' && args.length === 1) {
          currentUser = 'second@example.com';
          return { code: 0, stdout: 'OK', stderr: '' };
        }
        if (args[0] === 'usage' && args[1] === '--json') {
          return {
            code: 0,
            stdout: JSON.stringify({
              status: 'SUCCESS',
              command: {
                name: 'usage',
                data: {
                  groups: [{
                    buckets: [
                      { id: 'gemini-5h', window: '5h', remaining_fraction: 0.88, reset_time: '2026-12-16T16:00:00Z' },
                      { id: 'gemini-weekly', window: 'weekly', remaining_fraction: 0.75, reset_time: '2026-12-21T16:00:00Z' }
                    ]
                  }]
                }
              }
            }),
            stderr: ''
          };
        }
        return { code: 0, stdout: '', stderr: '' };
      }
    });

    await helper.probeAll();
    const fp1 = helper.getStatus().antigravityActiveFingerprint;

    const reqId = '77777777-7777-4777-8777-777777777777';
    writeFileSync(reqPath, JSON.stringify({
      version: 1,
      allowAntigravityGuidedSwitch: true,
      requests: [{
        id: reqId,
        action: 'loginAddAntigravity',
        forceInterrupt: true,
        createdAt: Date.now() / 1000 - 1,
        expiresAt: Date.now() / 1000 + 60
      }]
    }));
    await helper.drain();
    const st = helper.getStatus();
    const fp2 = st.antigravityActiveFingerprint;
    assert.equal(st.receipts[reqId].state, 'succeeded');
    assert.notEqual(fp2, fp1);
    assert.equal(st.antigravityAccountQuotas[fp2].pools[0].fiveHour.remainingPercent, 88);
    assert.ok(calls.includes('quit:Antigravity'));
    assert.ok(calls.includes('/fake/agy logout'));
    assert.ok(calls.includes('/fake/agy login'));
    assert.ok(calls.includes('launch:Antigravity'));
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

function apiFixture(t, options = {}) {
  const root = mkdtempSync(join(tmpdir(), 'tf-account-api-test-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const stateDir = join(root, 'state');
  const codexHome = join(root, 'codex');
  const vaultDir = join(root, 'vault');
  const ccSwitchDir = join(root, 'cc-switch');
  const systemConfigDir = join(root, 'system');
  const authPath = join(codexHome, 'auth.json');
  const configPath = join(codexHome, 'config.toml');
  const credentialsPath = join(vaultDir, 'codex-api', 'credentials.json');
  const requestPath = join(stateDir, 'account-helper-requests.json');
  const statusPath = join(stateDir, 'account-helper-status.json');
  const processes = { codexActiveCLI: 0, antigravityActiveCLI: 0, codexDesktopRunning: false, antigravityDesktopRunning: false };
  for (const dir of [codexHome, ccSwitchDir, systemConfigDir]) mkdirSync(dir, { mode: 0o700 });
  let epoch = 1810000000;
  const helperOptions = {
    home: root, codexHome, vaultDir, ccSwitchDir, systemConfigDir,
    environment: {},
    now: () => epoch,
    postSwitchVerifyDelayMs: 0,
    excludeBackup: () => {},
    findBinary: () => null,
    detectProcesses: async () => ({ ...processes }),
    quitApp: async () => true,
    launchApp: async () => true,
    queryCodexQuota: async () => null,
    requestAPIKey: async () => null,
    runCommand: async () => { throw new Error('unexpected command in API fixture'); },
    ...options
  };
  const helper = createAccountHelper(stateDir, helperOptions);
  function enqueue(action, fields = {}, allowed = true) {
    const request = { id: randomUUID(), createdAt: epoch, expiresAt: epoch + 240, action, ...fields };
    writeFileSync(requestPath, JSON.stringify({ version: 1, allowCodexQuickSwitch: allowed, requests: [request] }));
    return request.id;
  }
  async function send(action, fields, allowed) {
    const id = enqueue(action, fields, allowed);
    await helper.drain();
    return helper.getStatus().receipts[id];
  }
  return {
    root, stateDir, codexHome, vaultDir, ccSwitchDir, systemConfigDir, authPath, configPath,
    credentialsPath, statusPath, processes, helper, enqueue, send,
    advance: seconds => { epoch += seconds; },
    reopen: () => createAccountHelper(stateDir, helperOptions)
  };
}

const switchCLI = { policy: 'cliOnlyNoAppRestart' };
const subscriptionAuth = makeAuth('subscription-demo', 'subscription-owner', '2026-12-16T10:00:00Z', 'synthetic-subscription-refresh');
const retainedTOML = [
  '[mcp_servers.fixture]',
  'command = "fixture"',
  'args = [',
  '  "model_provider = an unrelated argument",',
  '  "# comment-like argument",',
  ']',
  ''
].join('\r\n');

test('API add, switch, restore and delete keep one route per key and preserve unrelated configuration', async t => {
  const compatibilityKey = 'synthetic-compatibility-key';
  const officialKey = 'synthetic-openai-key';
  const promptedHosts = [];
  const f = apiFixture(t, {
    requestAPIKey: async host => {
      promptedHosts.push(host);
      return host === 'api.openai.com' ? officialKey : compatibilityKey;
    }
  });
  const oldConfig = `# Existing CRLF settings\r\nmodel = "gpt-original"\r\n${retainedTOML}`;
  writeFileSync(f.authPath, subscriptionAuth);
  writeFileSync(f.configPath, oldConfig);
  await f.helper.probeAll();
  const original = f.helper.getStatus().codexActiveFingerprint;
  assert.ok(original);
  assert.equal(f.helper.getStatus().codexSubscriptionConfirmed, true);

  const adding = await f.send('addCodexAPI', {
    apiName: 'Sub2API', apiBaseURL: 'https://relay.example.test/v1/', apiModel: 'gpt-relay'
  });
  assert.equal(adding.state, 'succeeded');
  const [relay] = f.helper.getStatus().codexAPIAccounts;
  assert.equal(relay.endpointHost, 'relay.example.test');
  assert.equal(relay.source, 'custom');
  assert.match(relay.providerID, /^fill-[a-f0-9]{32}$/);
  assert.equal(readFileSync(f.authPath, 'utf8'), subscriptionAuth);
  assert.equal(readFileSync(f.configPath, 'utf8'), oldConfig);
  assert.equal(statSync(f.credentialsPath).mode & 0o777, 0o600);
  assert.equal(statSync(join(f.vaultDir, 'codex-api')).mode & 0o777, 0o700);

  f.processes.codexActiveCLI = 1;
  assert.equal((await f.send('switchCodexAPI', { targetFingerprint: relay.id, policy: 'blockWhenBusy' })).state, 'blocked_busy');
  assert.equal((await f.send('switchCodexAPI', { targetFingerprint: relay.id })).state, 'needs_confirmation');
  assert.equal(readFileSync(f.authPath, 'utf8'), subscriptionAuth);
  assert.equal((await f.send('switchCodexAPI', { targetFingerprint: relay.id, forceInterrupt: true })).state, 'succeeded');
  f.processes.codexActiveCLI = 0;
  let state = f.helper.getStatus();
  assert.deepEqual(state.activeCodexAPI, relay);
  assert.equal(state.codexActiveFingerprint, null);
  assert.equal(state.codexCanRestoreSubscription, true);
  assert.equal(state.codexSubscriptionConfirmed, false);
  assert.deepEqual(state.codexVaultFingerprints, [original]);
  assert.equal(JSON.parse(readFileSync(f.authPath, 'utf8')).OPENAI_API_KEY, compatibilityKey);
  assert.ok(readFileSync(f.configPath, 'utf8').includes(retainedTOML));
  assert.ok(readFileSync(f.configPath, 'utf8').includes('base_url = "https://relay.example.test/v1"'));
  assert.ok(!readFileSync(f.configPath, 'utf8').includes(compatibilityKey));
  assert.equal((await f.send('deleteCodexAPI', { targetFingerprint: relay.id })).state, 'failed');

  assert.equal((await f.send('addCodexAPI', { apiName: 'OpenAI API' })).state, 'succeeded');
  const openAI = f.helper.getStatus().codexAPIAccounts.find(account => account.source === 'openAI');
  assert.deepEqual(promptedHosts, ['relay.example.test', 'api.openai.com']);
  assert.equal(openAI.endpointHost, 'api.openai.com');
  assert.equal((await f.send('switchCodexAPI', { ...switchCLI, targetFingerprint: openAI.id })).state, 'succeeded');
  assert.equal(f.helper.getStatus().activeCodexAPI.id, openAI.id);
  assert.ok(readFileSync(f.configPath, 'utf8').includes('model = "gpt-relay"'));
  assert.equal((await f.send('restoreCodexSubscription', switchCLI)).state, 'succeeded');
  state = f.helper.getStatus();
  assert.equal(state.activeCodexAPI, null);
  assert.equal(state.codexActiveFingerprint, original);
  assert.equal(state.codexSubscriptionConfirmed, true);
  assert.equal(state.codexCanRestoreSubscription, false);
  assert.equal(readFileSync(f.authPath, 'utf8'), subscriptionAuth);
  assert.ok(readFileSync(f.configPath, 'utf8').includes('model = "gpt-original"\r\n'));
  assert.ok(readFileSync(f.configPath, 'utf8').includes(retainedTOML));
  assert.equal((await f.send('deleteCodexAPI', { targetFingerprint: relay.id })).state, 'succeeded');
  assert.equal(f.helper.getStatus().codexAPIAccounts.length, 1);
  assert.ok(!readFileSync(f.credentialsPath, 'utf8').includes(compatibilityKey));
  assert.deepEqual(readdirSync(join(f.vaultDir, 'codex-switch-backups')), []);
  for (const secret of [officialKey, compatibilityKey, 'synthetic-subscription-refresh']) {
    assert.ok(!readFileSync(f.statusPath, 'utf8').includes(secret));
  }
});

test('Sub2API stays one external route as upstream identities rotate', async t => {
  let quotaQueries = 0;
  const f = apiFixture(t, {
    findBinary: command => command === 'codex' ? '/fake/codex' : null,
    queryCodexQuota: async () => { quotaQueries += 1; }
  });
  const bearer = 'synthetic-relay-bearer';
  writeFileSync(f.configPath, [
    "'model_provider' = 'sub2api' # existing provider",
    '[model_providers."sub2api"]', 'name = "Sub2API"',
    "base_url = 'https://relay.example.test/v1'",
    `experimental_bearer_token = "${bearer}"`,
    'wire_api = "responses"'
  ].join('\n'));
  let active;
  for (const suffix of ['first', 'second', 'third']) {
    writeFileSync(f.authPath, makeAuth(`upstream-${suffix}`, `login-${suffix}`, '2026-12-16T10:00:00Z', `refresh-${suffix}`));
    await f.helper.probeAll({ refreshQuotas: true });
    const status = f.helper.getStatus();
    active ??= status.activeCodexAPI;
    assert.equal(active.name, 'Sub2API');
    assert.deepEqual(status.activeCodexAPI, active);
    assert.equal(status.codexActiveFingerprint, null);
    assert.equal(status.codexCanRestoreSubscription, false);
    assert.equal(status.codexSubscriptionConfirmed, false);
    assert.deepEqual(status.codexVaultFingerprints, []);
    assert.ok(!readFileSync(f.statusPath, 'utf8').includes(bearer));
    assert.ok(!readFileSync(f.statusPath, 'utf8').includes(`upstream-${suffix}`));
  }
  assert.equal(quotaQueries, 0);
  assert.equal((await f.send('captureCodex')).state, 'failed');
  assert.equal((await f.send('restoreCodexSubscription', switchCLI)).state, 'failed');
});

test('CC Switch selects current Codex providers from a read-only SQLite fixture', { skip: process.platform !== 'darwin' }, async t => {
  let database;
  const f = apiFixture(t, { runCommand: async (cmd, args, { cwd }) => {
    assert.equal(cmd, '/usr/bin/sqlite3');
    assert.equal(args.at(-2), database);
    assert.ok(args.includes('-readonly'));
    assert.ok(args.includes('-safe'));
    assert.match(args.at(-1), /PRAGMA query_only=ON; .*app_type = 'codex'/);
    try {
      return { code: 0, stdout: execFileSync(cmd, args, { cwd, env: {}, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] }), stderr: '' };
    } catch (error) {
      return { code: error.status, stdout: error.stdout, stderr: error.stderr };
    }
  } });
  database = join(f.ccSwitchDir, 'cc-switch.db');
  const settingsFile = join(f.ccSwitchDir, 'settings.json');
  function sqliteWrite(sql) {
    execFileSync('/usr/bin/sqlite3', ['-batch', '-bail', '-init', '/dev/null', database, sql],
      { cwd: f.root, env: {}, stdio: ['ignore', 'ignore', 'pipe'] });
  }
  function sqlString(value) { return "'" + value.replaceAll("'", "''") + "'"; }
  const relayKey = 'synthetic-cc-relay';
  const otherKey = 'synthetic-cc-other';
  const replacement = 'rotated-cc-relay-key';
  const relay = key => JSON.stringify({
    auth: { OPENAI_API_KEY: 'proxy_managed' },
    config: [
      "model_provider = 'relay'", "model = 'gpt-relay'", '[model_providers.relay]',
      "base_url = 'https://cc.example.test/v1'", "wire_api = 'responses'",
      `experimental_bearer_token = '${key}'`
    ].join('\n')
  });
  const other = JSON.stringify({ auth: { OPENAI_API_KEY: otherKey }, config: '' });
  const unsupported = JSON.stringify({ auth: { OPENAI_API_KEY: 'synthetic-cc-unsupported' }, config: "wire_api = 'chat'" });
  const leakingURL = JSON.stringify({ auth: { OPENAI_API_KEY: 'synthetic-bad-url' }, config: "base_url = 'https://cc.example.test/synthetic-bad-url/v1'" });
  sqliteWrite('CREATE TABLE providers(id TEXT, app_type TEXT, name TEXT, settings_config TEXT);');
  for (const values of [
    ['relay-row', 'codex', 'private@example.test', relay(relayKey)],
    ['official-row', 'codex', 'OpenAI entry', other],
    ['unsafe-url', 'codex', 'URL with credential', leakingURL],
    ['unsupported-row', 'codex', 'Chat Completions', unsupported],
    ['unrelated-row', 'claude', 'Other app', other]
  ]) {
    sqliteWrite(`INSERT INTO providers VALUES (${values.map(sqlString).join(',')});`);
  }
  writeFileSync(settingsFile, JSON.stringify({ current_provider_codex: 'relay-row' }));
  const sourceSettings = readFileSync(settingsFile);
  const initialDB = readFileSync(database);
  writeFileSync(f.authPath, subscriptionAuth);

  assert.equal((await f.send('listCCSwitchCodex')).state, 'succeeded');
  const list = f.helper.getStatus().ccSwitchCodexCandidates;
  assert.equal(list.length, 2);
  const selected = list.find(candidate => candidate.isCurrent);
  assert.deepEqual(Object.keys(selected).sort(), ['endpointHost', 'id', 'isCurrent', 'name']);
  assert.match(selected.id, /^[a-f0-9]{32}$/);
  assert.equal(selected.name, 'CC Switch 供应商');
  assert.equal(selected.endpointHost, 'cc.example.test');
  assert.deepEqual(readFileSync(database), initialDB);
  assert.ok(!existsSync(f.credentialsPath));

  sqliteWrite(`UPDATE providers SET settings_config = ${sqlString(relay(replacement))} WHERE id = 'relay-row';`);
  const changedDB = readFileSync(database);
  assert.equal((await f.send('importCCSwitchCodex', { ccSwitchCandidateIDs: [selected.id] })).state, 'failed');
  assert.ok(!existsSync(f.credentialsPath));
  assert.equal((await f.send('listCCSwitchCodex')).state, 'succeeded');
  assert.equal((await f.send('importCCSwitchCodex', { ccSwitchCandidateIDs: [selected.id] })).state, 'succeeded');
  const saved = f.helper.getStatus().codexAPIAccounts;
  assert.equal(saved.length, 1);
  assert.equal(saved[0].source, 'ccSwitch');
  assert.equal(saved[0].endpointHost, 'cc.example.test');
  assert.equal(f.helper.getStatus().activeCodexAPI, null);
  assert.equal(readFileSync(f.authPath, 'utf8'), subscriptionAuth);
  assert.deepEqual(readFileSync(database), changedDB);
  assert.deepEqual(readFileSync(settingsFile), sourceSettings);
  assert.deepEqual(readdirSync(f.ccSwitchDir).sort(), ['cc-switch.db', 'settings.json']);
  const publicState = readFileSync(f.statusPath, 'utf8');
  for (const secret of [relayKey, replacement, otherKey, 'relay-row', 'private@example.test', 'synthetic-bad-url']) {
    assert.ok(!publicState.includes(secret));
  }
  assert.equal(JSON.parse(readFileSync(f.credentialsPath, 'utf8'))[0].key, replacement);
});

test('rollback restores both files exactly after a partial credential write', async t => {
  const key = 'synthetic-failed-install';
  const writes = [];
  const f = apiFixture(t, {
    requestAPIKey: async () => key,
    writeSwitchFile: (path, content) => {
      writes.push([basename(path), content === null]);
      if (content === null) rmSync(path, { force: true });
      else if (path.endsWith('auth.json')) throw new Error(`synthetic write failure ${key}`);
      else writeFileSync(path, content, { mode: 0o600 });
    }
  });
  const oldConfig = 'model = "gpt-original"\r\n# keep the exact bytes\r\n';
  writeFileSync(f.configPath, oldConfig);
  writeFileSync(f.authPath, subscriptionAuth);
  assert.equal((await f.send('addCodexAPI', { apiName: 'Fixture' })).state, 'succeeded');
  const [account] = f.helper.getStatus().codexAPIAccounts;
  assert.equal((await f.send('switchCodexAPI', { ...switchCLI, targetFingerprint: account.id })).state, 'failed');
  assert.deepEqual(writes, [['auth.json', true], ['config.toml', false], ['auth.json', false]]);
  assert.equal(readFileSync(f.configPath, 'utf8'), oldConfig);
  assert.equal(readFileSync(f.authPath, 'utf8'), subscriptionAuth);
  assert.equal(f.helper.getStatus().codexSubscriptionConfirmed, true);
  assert.ok(!readFileSync(f.statusPath, 'utf8').includes(key));
  assert.deepEqual(readdirSync(join(f.vaultDir, 'codex-switch-backups')), []);
});

test('an interrupted pair recovers on helper restart and preserves unrelated external changes', async t => {
  const f = apiFixture(t);
  const initial = 'model = "gpt-fixture"\n';
  const staged = 'model_provider = "relay"\n[model_providers.relay]\nbase_url = "https://relay.example.test/v1"\n';
  const stagedAuth = JSON.stringify({ auth_mode: 'apikey', OPENAI_API_KEY: 'synthetic-crash-key' });
  const salt = readFileSync(join(f.vaultDir, 'salt.bin'));
  const journalPath = join(f.vaultDir, `codex-switch-${saltedFingerprint(salt, 'home', f.codexHome)}.json`);
  const backupName = 'switch-Case12';
  const backupDir = join(f.vaultDir, 'codex-switch-backups', backupName);
  const digest = text => createHash('sha256').update(text).digest('hex');
  function simulateInterruption(config) {
    mkdirSync(backupDir, { recursive: true, mode: 0o700 });
    writeFileSync(join(backupDir, 'config.toml'), initial, { mode: 0o600 });
    writeFileSync(join(backupDir, 'auth.json'), subscriptionAuth, { mode: 0o600 });
    writeFileSync(journalPath, JSON.stringify({
      backup: backupName,
      previousVersions: [digest(initial), digest(subscriptionAuth)],
      nextVersions: [digest(staged), digest(stagedAuth)]
    }), { mode: 0o600 });
    writeFileSync(f.configPath, config, { mode: 0o600 });
    rmSync(f.authPath, { force: true });
  }
  simulateInterruption(staged);
  const restarted = f.reopen();
  await restarted.probeAll();
  assert.equal(readFileSync(f.configPath, 'utf8'), initial);
  assert.equal(readFileSync(f.authPath, 'utf8'), subscriptionAuth);
  assert.equal(restarted.getStatus().codexSubscriptionConfirmed, true);
  assert.equal(existsSync(journalPath), false);
  assert.equal(existsSync(backupDir), false);

  const external = 'model = "manually-updated"\n';
  simulateInterruption(external);
  await restarted.probeAll();
  assert.equal(readFileSync(f.configPath, 'utf8'), external);
  assert.equal(existsSync(f.authPath), false);
  assert.equal(existsSync(journalPath), true);
  assert.equal(existsSync(backupDir), true);
  assert.equal(restarted.getStatus().codexSubscriptionConfirmed, false);
  assert.match(restarted.getStatus().lastDriftWarning, /备份已保留/);
});

test('auth overrides block Codex switching before writing the transaction', async t => {
  for (const testCase of [
    { environment: { OPENAI_API_KEY: 'environment-secret-fixture' } },
    { config: '[profiles.other]\nmodel = "dummy"\n', rootConfig: 'profile = "other"\n' },
    { system: 'cli_auth_credentials_store = "keyring"\n' },
    { requirements: 'forced_login_method = "chatgpt"\n' }
  ]) {
    const f = apiFixture(t, { environment: testCase.environment ?? {}, requestAPIKey: async () => 'synthetic-policy-key' });
    const config = (testCase.rootConfig ?? '') + (testCase.config ?? 'model = "gpt-original"\n');
    writeFileSync(f.configPath, config);
    writeFileSync(f.authPath, subscriptionAuth);
    if (testCase.system) writeFileSync(join(f.systemConfigDir, 'config.toml'), testCase.system);
    if (testCase.requirements) writeFileSync(join(f.systemConfigDir, 'requirements.toml'), testCase.requirements);
    assert.equal((await f.send('addCodexAPI', { apiName: 'Fixture' })).state, 'succeeded');
    const [account] = f.helper.getStatus().codexAPIAccounts;
    assert.equal((await f.send('switchCodexAPI', { ...switchCLI, targetFingerprint: account.id })).state, 'failed');
    assert.equal(readFileSync(f.configPath, 'utf8'), config);
    assert.equal(readFileSync(f.authPath, 'utf8'), subscriptionAuth);
    assert.equal(existsSync(join(f.vaultDir, 'codex-switch-backups')), false);
    assert.ok(!readFileSync(f.statusPath, 'utf8').includes('environment-secret-fixture'));
  }
});

test('running key prompt keeps a heartbeat and never exposes original errors or replays a request', async t => {
  const rawError = 'synthetic secret from failed key prompt';
  let prompts = 0;
  let rejectPrompt;
  const f = apiFixture(t, { requestAPIKey: async () => {
    prompts += 1;
    return new Promise((_, reject) => { rejectPrompt = reject; });
  } });
  assert.equal((await f.send('addCodexAPI', { apiName: 'Disabled' }, false)).state, 'failed');
  assert.equal((await f.send('addCodexAPI', { apiName: 'Invalid', apiBaseURL: 'https://relay.example.test/sk-in-path' })).state, 'failed');
  const id = f.enqueue('addCodexAPI', { apiName: 'Fixture' });
  const running = f.helper.drain();
  assert.equal(f.helper.getStatus().receipts[id].state, 'running');
  const firstHeartbeat = f.helper.getStatus().heartbeat;
  f.advance(60);
  await f.helper.drain();
  assert.equal(f.helper.getStatus().heartbeat, firstHeartbeat + 60);
  assert.equal(f.helper.getStatus().receipts[id].state, 'running');
  rejectPrompt(new Error(rawError));
  await running;
  assert.equal(f.helper.getStatus().receipts[id].state, 'failed');
  assert.ok(!readFileSync(f.statusPath, 'utf8').includes(rawError));
  assert.equal(existsSync(f.credentialsPath), false);
  await f.helper.drain();
  await f.reopen().drain();
  assert.equal(prompts, 1);
});

test('CC Switch 4.x lists distinct managed sign-ins and keeps them out of key import', { skip: process.platform !== 'darwin' }, async t => {
  const f = apiFixture(t, {
    runCommand: async (cmd, args, { cwd }) => {
      assert.equal(cmd, '/usr/bin/sqlite3');
      assert.ok(args.includes('-readonly'));
      assert.ok(args.includes('-safe'));
      const stdout = execFileSync(cmd, args, { cwd, env: {}, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
      assert.doesNotMatch(stdout, /binding-fixture|synthetic-managed/);
      return { code: 0, stdout, stderr: '' };
    }
  });
  const db = join(f.ccSwitchDir, 'cc-switch.db');
  const write = sql => execFileSync('/usr/bin/sqlite3', ['-batch', '-bail', '-init', '/dev/null', db, sql], { env: {} });
  const q = value => "'" + String(value).replaceAll("'", "''") + "'";
  write('CREATE TABLE providers(id TEXT, app_type TEXT, name TEXT, settings_config TEXT, meta TEXT, category TEXT, is_current INT, sort_index INT);');
  function row(id, name, config, binding, isCurrent, order, category = 'official') {
    const meta = binding === null ? '{' : JSON.stringify({ authBinding: {
      source: 'managed_account', authProvider: 'codex_oauth', accountId: binding
    } });
    const values = [id, 'codex', name, JSON.stringify(config), meta, category, isCurrent, order];
    write('INSERT INTO providers VALUES (' + values.map(q).join(',') + ');');
  }
  row('one', 'Work', { auth: { tokens: { access_token: 'synthetic-managed' } } }, 'binding-fixture-A', 0, 1);
  row('two', 'Work', {}, 'binding-fixture-B', 1, 2);
  row('two-copy', 'Work', {}, 'binding-fixture-B', 0, 3);
  row('env', 'Relay API', { env: { OPENAI_API_KEY: 'synthetic-env-key', OPENAI_BASE_URL: 'https://relay.example.test/v1' } }, null, 0, 4, 'custom');
  row('auth', 'OpenAI API', { auth: JSON.stringify({ OPENAI_API_KEY: 'synthetic-auth-key' }) }, null, 0, 5);
  writeFileSync(join(f.ccSwitchDir, 'settings.json'), JSON.stringify({ currentProviderCodex: 'stale-id' }));
  const before = readFileSync(db);
  assert.equal((await f.send('listCCSwitchCodex')).state, 'succeeded');
  const candidates = f.helper.getStatus().ccSwitchCodexCandidates;
  const logins = candidates.filter(c => c.kind === 'openai');
  assert.equal(logins.length, 2);
  assert.equal(new Set(logins.map(l => l.id)).size, 2);
  assert.deepEqual(logins.map(c => c.name), ['Work', 'Work']);
  assert.equal(logins.filter(c => c.isCurrent).length, 1);
  assert.equal(candidates.length, 4);
  assert.doesNotMatch(JSON.stringify(candidates), /synthetic-|binding-fixture|accountId|authBinding/);
  assert.equal((await f.send('importCCSwitchCodex', { ccSwitchCandidateIDs: [logins[0].id] })).state, 'failed');
  assert.ok(!existsSync(f.credentialsPath));
  const api = candidates.find(c => c.endpointHost === 'relay.example.test');
  assert.equal((await f.send('importCCSwitchCodex', { ccSwitchCandidateIDs: [api.id] })).state, 'succeeded');
  assert.equal(f.helper.getStatus().codexAPIAccounts.length, 1);
  assert.deepEqual(readFileSync(db), before);
  assert.ok(!existsSync(f.authPath));
  write("DELETE FROM providers WHERE id = 'two' OR id = 'two-copy';");
  assert.equal((await f.send('listCCSwitchCodex')).state, 'succeeded');
  assert.equal(f.helper.getStatus().ccSwitchCodexCandidates.filter(c => c.kind === 'openai').length, 1);
});


test('pinned handoff requires confirmation from both helpers and never restarts the desktop', async t => {
  const { createWorker } = await import('./fill-quota-auto-resume.mjs');
  let restarts = 0;
  const epoch = 1810000000;
  const w = remainingPercent => ({
    remainingPercent, observedAt: new Date(epoch * 1000).toISOString(),
    resetsAt: new Date((epoch + 3000) * 1000).toISOString()
  });
  const f = apiFixture(t, {
    findBinary: name => name === 'codex' ? '/fixtures/codex' : null,
    queryCodexQuota: async (_cmd, dir) => {
      const active = JSON.parse(readFileSync(join(dir, 'auth.json'))).tokens.account_id === 'subscription-demo';
      return { fiveHour: w(active ? 0 : 91), weekly: w(30), updatedAt: w(1).observedAt };
    },
    quitApp: async () => { restarts++; return true; },
    launchApp: async () => { restarts++; return true; },
    runCommand: async (_cmd, args, opts) => {
      if (args[0] === 'login' && args.length === 1) {
        writeFileSync(join(opts.env.CODEX_HOME, 'auth.json'), makeAuth('backup', 'fixture', '2026-12-16T12:00:00Z', 'fixture-value'));
      }
      return { code: 0, stdout: '', stderr: '' };
    }
  });
  writeFileSync(f.authPath, subscriptionAuth);
  await f.helper.probeAll({ autoCaptureCodex: true, refreshQuotas: true });
  const expectedSource = f.helper.getStatus().codexActiveFingerprint;
  const targetFingerprint = (await f.send('loginAddCodex')).fingerprint;
  const fields = { expectedSource, targetFingerprint, policy: 'cliOnlyNoAppRestart', limitAt: epoch - 2, forceInterrupt: false };
  const action = 'persistentSwitchCodex';
  f.processes.codexDesktopRunning = true;
  f.processes.codexActiveCLI = 1;
  assert.equal((await f.send(action, fields)).state, 'failed');
  f.processes.codexActiveCLI = 0;
  for (const changed of [{forceInterrupt:true}, {policy:'confirmAndRestartApp'}, {limitAt:epoch + 9}, {expectedSource:'invalid'}]) {
    assert.equal((await f.send(action, { ...fields, ...changed })).state, 'failed');
  }
  assert.equal(readFileSync(f.authPath, 'utf8'), subscriptionAuth);
  const id = f.enqueue(action, fields);
  await f.helper.drain();
  const status = f.helper.getStatus();
  assert.equal(status.receipts[id].state, 'succeeded');
  assert.equal(status.codexActiveFingerprint, targetFingerprint);
  assert.equal(restarts, 0);
  const target = { sessionID: randomUUID(), workingDirectory: f.root };
  const job = { id, provider: 'codex', target, prompt: 'continue', handoffAccount: targetFingerprint, createdAt: epoch, expiresAt: epoch + 30 };
  const calls = [];
  const drain = async () => {
    const worker = createWorker(f.stateDir, { now: () => epoch, findExecutable: () => '/fixture/codex',
      run: async args => { calls.push(args); return 'succeeded'; } });
    await worker.drain();
  };
  const queue = jobs => writeFileSync(join(f.stateDir, 'auto-resume-queue.json'), JSON.stringify({ version: 1, jobs }));
  queue([{ ...job, target: {} }, { ...job, id: randomUUID() }, { ...job, target: { ...target, sessionID: '--last' } }]);
  await drain();
  assert.equal(calls.length, 0);
  queue([job, job]);
  await drain();
  await drain();
  assert.equal(calls.length, 1);
  assert.equal(calls[0].cwd, f.root);
  assert.ok(calls[0].args.includes(target.sessionID));
  assert.ok(!calls[0].args.includes('--last'));
});


test('a disabled account module does not probe or replay its old work after enabling', async t => {
  let probes = 0;
  const f = apiFixture(t, { detectProcesses: async () => { probes++; return {}; } });
  const policy = (accounts, accountsSince) => writeFileSync(join(f.stateDir, 'module-runtime.json'),
    JSON.stringify({ version: 1, accounts, accountsSince, activity: false, activitySince: 0 }));
  const id = f.enqueue('probe');
  policy(false, 0);
  await f.helper.drain();
  assert.equal(probes, 0);
  f.advance(2);
  policy(true, 1810000001);
  await f.helper.drain();
  assert.ok(probes > 0);
  assert.equal(f.helper.getStatus().receipts[id], undefined);
  assert.equal((await f.send('probe')).state, 'succeeded');
});

function syntheticLogin(claims, email = 'demo@example.invalid') {
  const value = JSON.parse(subscriptionAuth);
  const body = Buffer.from(JSON.stringify({ email, 'https://api.openai.com/auth': claims })).toString('base64url');
  value.tokens.id_token = 'example.' + body + '.sample';
  value.tokens.access_token = 'unused';
  return value;
}

test('display-only subscription names retain the stated tier and reject unrelated claims', () => {
  for (const [raw, expected] of [['plus', 'Plus'], ['business', 'Workspace Business'], ['pro', 'Pro'],
    ['pro-100', 'Pro 100'], ['Pro_200', 'Pro 200'], ['pro500', 'Pro 500'], ['pro 20x', null],
    ['pro_400', null], ['not-a-plan', null]]) {
    const auth = syntheticLogin({ chatgpt_account_id: 'subscription-demo', chatgpt_plan_type: raw });
    assert.deepEqual(subscriptionDisplay(auth), { email: 'demo@example.invalid', plan: expected });
    assert.equal(subscriptionDisplay({ ...auth, OPENAI_API_KEY: 'fixture' }), null);
  }
  const specific = syntheticLogin({ chatgpt_plan_type: 'pro' });
  specific.tokens.plan_type = 'pro_500';
  assert.equal(subscriptionDisplay(specific).plan, 'Pro 500');
  specific.plan_type = 'pro-100';
  assert.equal(subscriptionDisplay(specific).plan, 'Pro');
  assert.equal(subscriptionDisplay(syntheticLogin({ chatgpt_account_id: 'someone-else' })), null);
  assert.equal(subscriptionDisplay(syntheticLogin({}, 'private\nextra@example.invalid')), null);
  assert.equal(subscriptionDisplay(JSON.parse(subscriptionAuth)), null);
});

test('mailboxes appear only in a one-time private response for an explicit account screen request', async t => {
  const f = apiFixture(t, {
    findBinary: name => name === 'agy' ? 'simulated' : null,
    runCommand: async (_, args) => args[0] === 'login'
      ? { code: 0, stdout: 'Signed in as Example@sample.invalid (Google AI Pro)' } : { code: 1 }
  });
  const login = syntheticLogin({ chatgpt_plan_type: 'business' });
  writeFileSync(f.authPath, JSON.stringify(login), { mode: 0o600 });
  await f.helper.probeAll();
  const list = () => readdirSync(f.stateDir).filter(x => x.startsWith('account-display-'));
  assert.deepEqual(list(), []);
  const id = f.enqueue('probe', { includeDisplay: true });
  await f.helper.drain();
  const file = join(f.stateDir, 'account-display-' + id + '.json');
  assert.equal(statSync(file).mode & 0o777, 0o600);
  const reply = readFileSync(file, 'utf8');
  const status = f.helper.getStatus();
  const parsed = JSON.parse(reply);
  assert.equal(parsed.request, id);
  assert.deepEqual(parsed.accounts[status.codexActiveFingerprint], {
    email: 'demo@example.invalid', plan: 'Workspace Business', provider: 'codex'
  });
  assert.deepEqual(parsed.accounts[status.antigravityActiveFingerprint], {
    email: 'example@sample.invalid', plan: 'Google AI Pro', provider: 'antigravity'
  });
  assert.doesNotMatch(reply, /unused|synthetic-subscription-refresh|subscription-demo|id_token/);
  assert.doesNotMatch(JSON.stringify(status), /@|sentinel|example\.invalid|sample\.invalid/);
  f.reopen();
  assert.deepEqual(list(), []);
});

test('exportFillStatusToHome merges app status and direct Antigravity quota with privacy safety', t => {
  const root = mkdtempSync(join(tmpdir(), 'fill-status-export-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const stateDir = join(root, 'state');
  const bridgeDir = join(root, '.fill', 'agent-bridge');
  mkdirSync(stateDir, { recursive: true });
  mkdirSync(bridgeDir, { recursive: true });

  writeFileSync(join(stateDir, 'status.json'), JSON.stringify({
    schemaVersion: 2,
    updatedAt: '2026-12-25T10:00:00Z',
    timezone: 'Asia/Shanghai',
    liveSummary: 'Codex 正在修改文件（Fill）',
    activeCount: 1,
    needsAttentionCount: 0,
    agents: [{
      id: 'codex:1',
      agent: 'Codex',
      state: 'running',
      stage: '正在修改文件',
      taskTitle: '优化总览',
      workspace: 'Fill',
      needsAttention: false
    }],
    resets: [{
      id: 'codex:default:7d',
      agent: 'Codex',
      pool: 'Default',
      window: '7d',
      remainingPercent: 4,
      resetsAt: '2026-12-27T00:35:00Z'
    }]
  }));
  writeFileSync(join(bridgeDir, 'antigravity-account-quota.json'), JSON.stringify({
    schemaVersion: 1,
    updatedAt: '2026-12-25T10:05:00Z',
    pools: [{
      id: '3p',
      title: 'Claude / GPT',
      weekly: { remainingPercent: 0, resetsAt: '2026-12-26T16:12:00Z', observedAt: '2026-12-25T10:05:00Z' }
    }]
  }));

  const snap = exportFillStatusToHome({
    home: root,
    stateDir,
    bridgeDir,
    nowMs: Date.parse('2026-12-25T10:10:00Z')
  });
  assert.equal(snap.schemaVersion, 2);
  assert.equal(snap.activeCount, 1);
  assert.equal(snap.agents[0].agent, 'Codex');
  assert.equal(snap.resets.length, 2);
  assert.ok(existsSync(join(root, '.fill', 'status.json')));
  assert.ok(existsSync(join(root, '.fill', 'resets.md')));
  const text = formatStatusText(snap);
  assert.match(text, /Codex/);
  assert.match(text, /Claude \/ GPT/);
});
