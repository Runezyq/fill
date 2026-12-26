#!/usr/bin/env node
import { execFile, spawn } from 'node:child_process';
import { createHash, createHmac, randomBytes, randomUUID } from 'node:crypto';
import {
  accessSync,
  chmodSync,
  closeSync,
  constants,
  existsSync,
  fstatSync,
  fsyncSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  openSync,
  readdirSync,
  readFileSync,
  renameSync,
  rmSync,
  statSync,
  unlinkSync,
  watch,
  writeFileSync,
  writeSync
} from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

const requestFileName = 'account-helper-requests.json';
const modulePolicyName = 'module-runtime.json';

function allowsAccountWork(dir, request = null) {
  const file = join(dir, modulePolicyName);
  if (!existsSync(file)) return true; // Legacy installations.
  const state = readJSON(file);
  if (state?.version !== 1 || state.accounts !== true || !Number.isFinite(state.accountsSince)) return false;
  if (!request) return true;
  if (request.action === 'persistentSwitchCodex' &&
      (state.activity !== true || !(request.createdAt >= state.activitySince))) return false;
  return request.createdAt >= state.accountsSince;
}

const statusFileName = 'account-helper-status.json';
const heartbeatIntervalMs = 15_000;
const codexQuotaRefreshIntervalMs = 120_000;
const requestLifetimeSeconds = 300;
const receiptLifetimeSeconds = 7 * 86400;
const uuidPattern = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i;
const fingerprintPattern = /^[a-f0-9]{8,16}$/;
// An in-place upgrade can keep the existing storage namespace. Standalone
// copies always use Fill. Never accept a path from a request or environment.
function installedNamespace() {
  const here = dirname(fileURLToPath(import.meta.url));
  if (!here.endsWith('.app/Contents/Resources')) return 'fill';
  const config = join(here, 'fill-installation.json');
  if (!existsSync(config)) return 'fill';
  const value = JSON.parse(readFileSync(config, 'utf8')).existingStore;
  if (typeof value !== 'string' || !/^[A-Za-z][A-Za-z0-9]{0,39}$/.test(value)) {
    throw new Error('Invalid application storage namespace');
  }
  return value.toLowerCase();
}
const storageName = installedNamespace();
const managedProviderPattern = new RegExp('^' + storageName + '-[a-f0-9]{32}$');
const officialAPIBase = 'https://api.openai.com/v1';
const officialChatGPTBase = 'https://chatgpt.com/backend-api';
const validPolicies = new Set(['confirmAndRestartApp', 'blockWhenBusy', 'cliOnlyNoAppRestart']);
const apiActions = new Set([
  'addCodexAPI', 'listCCSwitchCodex', 'importCCSwitchCodex', 'switchCodexAPI',
  'deleteCodexAPI', 'restoreCodexSubscription'
]);
const validActions = new Set([
  ...apiActions, 'probe', 'refreshQuotas', 'captureCodex', 'loginAddCodex',
  'switchCodex', 'persistentSwitchCodex', 'loginAddAntigravity', 'switchAntigravityGuided', 'deleteCodexSnapshot', 'shutdown'
]);
const nowSeconds = () => Date.now() / 1000;

function readJSON(filePath) {
  try {
    const raw = readRegularFile(filePath);
    return raw === null ? null : JSON.parse(raw.toString('utf8'));
  } catch {
    return null;
  }
}

export function atomicWriteFile(filePath, content, mode = 0o600) {
  mkdirSync(dirname(filePath), { recursive: true, mode: 0o700 });
  const tempPath = `${filePath}.${randomUUID()}.tmp`;
  const fd = openSync(tempPath, 'wx', mode);
  try {
    try {
      writeFileSync(fd, content);
      fsyncSync(fd);
    } finally {
      closeSync(fd);
    }
    renameSync(tempPath, filePath);
  } finally {
    rmSync(tempPath, { force: true });
  }
}

function atomicJSON(filePath, data) {
  atomicWriteFile(filePath, `${JSON.stringify(data)}\n`, 0o600);
}

function ensurePrivateDirectory(path) {
  mkdirSync(path, { recursive: true, mode: 0o700 });
  const stat = lstatSync(path);
  if (!stat.isDirectory() || (process.getuid && stat.uid !== process.getuid())) {
    throw new Error('invalid account vault directory');
  }
  chmodSync(path, 0o700);
}

export function ensureVault(vaultDir, { excludeBackup = excludeFromTimeMachine } = {}) {
  ensurePrivateDirectory(vaultDir);
  const codexDir = join(vaultDir, 'codex');
  ensurePrivateDirectory(codexDir);

  const saltPath = join(vaultDir, 'salt.bin');
  let salt = readRegularFile(saltPath);
  if (!salt || salt.length < 32) {
    salt = randomBytes(32);
    const tmp = `${saltPath}.${process.pid}.tmp`;
    const fd = openSync(tmp, 'wx', 0o600);
    try {
      writeSync(fd, salt);
      fsyncSync(fd);
    } finally {
      closeSync(fd);
    }
    chmodSync(tmp, 0o600);
    renameSync(tmp, saltPath);
    try {
      excludeBackup(vaultDir);
    } catch {
      // Best-effort Time Machine exclusion.
    }
  }
  return { salt, codexDir };
}

function excludeFromTimeMachine(dirPath) {
  if (process.platform !== 'darwin') return;
  execFile('/usr/bin/tmutil', ['addexclusion', dirPath], { timeout: 3000 }, () => {});
}

export function saltedFingerprint(salt, provider, rawIdentity) {
  const normalized = String(rawIdentity || '').trim().toLowerCase();
  if (!normalized) return null;
  return createHmac('sha256', salt)
    .update(`${provider}:${normalized}`)
    .digest('hex')
    .slice(0, 8);
}

function readRegularFile(filePath) {
  let fd;
  try {
    fd = openSync(filePath, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  } catch (error) {
    if (error.code === 'ENOENT') return null;
    throw error;
  }
  try {
    const stat = fstatSync(fd);
    if (!stat.isFile() || stat.size > 4 * 1024 * 1024) throw new Error('unsupported file');
    return readFileSync(fd);
  } finally {
    closeSync(fd);
  }
}

// Inspect TOML statement boundaries so edits cannot confuse a quoted value, a multiline
// array, or a child table with a top-level setting. Leave unedited statements byte-for-byte.
function tomlStatements(text) {
  const rows = [];
  const stack = [];
  let start = 0;
  let quote = '';
  let comment = false;
  for (let i = 0; i < text.length; i += 1) {
    const ch = text[i];
    if (quote) {
      if (ch === '\\' && quote[0] === '"') {
        i += 1;
      } else if (text.startsWith(quote, i)) {
        i += quote.length - 1;
        if (quote.length === 3) {
          while (text[i + 1] === quote[0]) i += 1;
        }
        quote = '';
      } else if (ch === '\n' && quote.length === 1) {
        throw new Error('unterminated TOML string');
      }
      continue;
    }
    if (ch === '\n') {
      comment = false;
      if (stack.length === 0) {
        rows.push(text.slice(start, i + 1));
        start = i + 1;
      }
    } else if (!comment) {
      if (ch === '#') {
        comment = true;
      } else if (ch === '"' || ch === "'") {
        quote = text.startsWith(ch.repeat(3), i) ? ch.repeat(3) : ch;
        i += quote.length - 1;
      } else if (ch === '[' || ch === '{') {
        stack.push(ch === '[' ? ']' : '}');
      } else if ((ch === ']' || ch === '}') && stack.pop() !== ch) {
        throw new Error('unbalanced TOML');
      }
    }
  }
  if (quote || stack.length > 0) throw new Error('unterminated TOML');
  if (start < text.length) rows.push(text.slice(start));
  return rows;
}

const tomlKeyPart = String.raw`(?:[A-Za-z0-9_-]+|"(?:[^"\\\r\n]|\\.)*"|'[^'\r\n]*')`;
const tomlKeyPath = `${tomlKeyPart}(?:[ \\t]*\\.[ \\t]*${tomlKeyPart})*`;
const tomlAssignment = new RegExp(`^(${tomlKeyPath})[ \\t]*=([\\s\\S]*)$`);
const tomlTable = new RegExp(`^\\[(\\[?)[ \\t]*(${tomlKeyPath})[ \\t]*\\](\\]?)\\s*(?:#[^\\r\\n]*)?$`);

function tomlString(raw) {
  if (typeof raw !== 'string') return null;
  const match = raw.trim().match(/^("(?:[^"\\\r\n]|\\.)*"|'[^'\r\n]*')\s*(?:#[^\r\n]*)?$/);
  if (!match) return null;
  const token = match[1];
  return token.startsWith("'") ? token.slice(1, -1) : JSON.parse(token);
}

function tomlPath(raw) {
  return Array.from(raw.matchAll(new RegExp(tomlKeyPart, 'g')), ([part]) => {
    return part.startsWith('"') || part.startsWith("'") ? tomlString(part) : part;
  });
}

function parseCodexConfig(rawText) {
  let section = [];
  let seenTable = false;
  const fields = new Map();
  const rows = tomlStatements(rawText).map(raw => {
    const line = raw.trim();
    if (!line || line.startsWith('#')) return { raw, path: section, root: !seenTable };
    const table = line.match(tomlTable);
    if (table && Boolean(table[1]) === Boolean(table[3])) {
      section = tomlPath(table[2]);
      seenTable = true;
      return { raw, path: section, root: false };
    }
    const assignment = line.match(tomlAssignment);
    if (!assignment) throw new Error('unsupported TOML statement');
    const path = [...section, ...tomlPath(assignment[1])];
    const key = JSON.stringify(path);
    // An array of tables may repeat the same field paths in unrelated parts of the file.
    // The route and auth settings are scalar and must never be ambiguous.
    if (fields.has(key) && (path.length === 1 || path[0] === 'model_providers' || path[0] === 'profiles')) {
      throw new Error('ambiguous Codex setting');
    }
    fields.set(key, assignment[2]);
    return { raw, path, root: !seenTable };
  });
  const get = (...path) => fields.get(JSON.stringify(path));
  const string = (...path) => tomlString(get(...path));
  return { rows, get, string };
}

function credentialStoreMode(config) {
  const value = config.get('cli_auth_credentials_store');
  if (value === undefined) return 'file';
  const mode = config.string('cli_auth_credentials_store');
  return ['file', 'auto', 'keyring', 'ephemeral'].includes(mode) ? mode : 'unknown';
}

export function parseCodexCredentialStoreMode(codexHome) {
  try {
    const config = readRegularFile(join(codexHome, 'config.toml'));
    return credentialStoreMode(parseCodexConfig(config?.toString('utf8') ?? ''));
  } catch {
    return 'unknown';
  }
}

export function extractCodexIdentity(authData) {
  if (!authData || typeof authData !== 'object') return null;
  if (authData.OPENAI_API_KEY || (authData.auth_mode && authData.auth_mode !== 'chatgpt')) return null;
  const tokens = authData.tokens;
  if (!tokens || typeof tokens !== 'object') return null;
  const accountId = typeof tokens.account_id === 'string' ? tokens.account_id.trim() : '';
  const ownerId = typeof tokens.login_owner_id === 'string' ? tokens.login_owner_id.trim() : '';
  if (!accountId && !ownerId) return null;
  return `${accountId}:${ownerId}`;
}

// UI only. Display claims must never authorize a switch or enter the heartbeat,
// quota history, exported ledger, error messages or shareable cards.
function mailbox(value) {
  if (typeof value !== 'string' || value.length > 254) return null;
  const text = value.trim();
  return /^[\p{L}\p{N}_.+\-']{1,64}@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)+$/u.test(text) ? text : null;
}

function planTitle(raw, google = false) {
  if (typeof raw !== 'string' || raw.length > 48) return null;
  const value = raw.toLowerCase().replace(/[_\s-]+/g, ' ').trim();
  if (google) {
    const tier = value.match(/^(?:google (?:one )?ai )?(pro|ultra|plus|free)$/)?.[1];
    return tier ? (tier === 'free' ? 'Free' : 'Google AI ' + tier[0].toUpperCase() + tier.slice(1)) : null;
  }
  const name = value.replace(/^chatgpt /, '');
  const pro = name.match(/^pro ?(100|200|500)$/);
  return pro ? 'Pro ' + pro[1] : new Map([
    ['business', 'Workspace Business'], ['workspace business', 'Workspace Business'],
    ['team', 'Workspace Team'], ['plus', 'Plus'], ['pro', 'Pro'], ['free', 'Free'],
    ['edu', 'Edu'], ['enterprise', 'Enterprise'], ['go', 'Go']
  ]).get(name) ?? null;
}

function tokenDisplayClaims(token) {
  if (typeof token !== 'string' || token.length > 65536) return null;
  const parts = token.split('.');
  if (parts.length !== 3 || !/^[\w-]+$/.test(parts[1])) return null;
  try { return JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8')); }
  catch { return null; }
}

function reportedPlan(values) {
  const known = values.map(v => planTitle(v)).filter(Boolean);
  if (known[0] !== 'Pro') return known[0] ?? null;
  const tiers = new Set(known.filter(v => v.startsWith('Pro ')));
  return tiers.size === 1 ? [...tiers][0] : 'Pro';
}

export function subscriptionDisplay(auth) {
  if (!extractCodexIdentity(auth)) return null;
  const tokens = auth.tokens;
  const info = [tokens.id_token, tokens.access_token].map(tokenDisplayClaims).filter(Boolean);
  const claims = info.map(entry => entry['https://api.openai.com/auth']).filter(Boolean);
  if (claims.some(c => c.chatgpt_account_id && tokens.account_id && c.chatgpt_account_id !== tokens.account_id)) return null;
  const emails = info.flatMap(c => [mailbox(c?.email), mailbox(c?.['https://api.openai.com/profile']?.email)]).filter(Boolean);
  if (new Set(emails.map(x => x.toLowerCase())).size > 1) return null;
  const email = emails[0] ?? mailbox(tokens.email) ?? mailbox(auth.email);
  const plan = reportedPlan([...claims.map(c => c.chatgpt_plan_type), ...info.map(c => c.chatgpt_plan_type),
    tokens.plan_type, auth.plan_type]);
  return email || plan ? { email, plan } : null;
}

export function parseRefreshEpoch(authData) {
  if (!authData || typeof authData !== 'object') return 0;
  const parsed = Date.parse(authData.last_refresh || '');
  return Number.isFinite(parsed) ? parsed : 0;
}

function apiEndpoint(value, entered = false) {
  if (typeof value !== 'string' || value.length > 2048 || /[\s\p{Cc}\p{Cf}\\?#]/u.test(value)
    || !/^https?:\/\/[^/]+/.test(value)) return null;
  if (entered && (Buffer.byteLength(value) > 512 || value.includes('%'))) return null;
  try {
    const url = new URL(value);
    const isLoopback = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname);
    if (url.username || url.password || !url.hostname || url.port === '0'
      || (!isLoopback && url.protocol !== 'https:') || /sk-/i.test(decodeURIComponent(url.href))) return null;
    return url.href.replace(/\/+$/, '');
  } catch {
    return null;
  }
}

function apiKey(value) {
  const key = typeof value === 'string' ? value.trim() : '';
  if (!/^[\x21-\x7e]{8,8192}$/.test(key) || /^(proxy_managed|your[_-]?api[_-]?key|placeholder)$/i.test(key)) return null;
  return key;
}

function containsSecret(value, secrets) {
  const lower = value.toLowerCase();
  return secrets.some(secret => typeof secret === 'string' && secret.length >= 8 && lower.includes(secret.toLowerCase()));
}

function safeLabel(value, secrets, fallback, maximum = 60) {
  if (typeof value !== 'string') return fallback;
  const text = value.replace(/[\p{Cc}\p{Cf}]/gu, ' ').trim();
  if (!text || /@|sk-|\bbearer\s+\S{8,}|\beyJ[A-Za-z\d_-]{8,}\./i.test(text)) return fallback;
  return containsSecret(text, secrets) ? fallback : text.slice(0, maximum);
}

function modelName(value) {
  const name = typeof value === 'string' ? value.trim() : '';
  return /^[a-z0-9][a-z0-9_./:@+-]{0,119}$/i.test(name) ? name : null;
}

function endpointHost(baseURL, secrets) {
  try {
    return safeLabel(new URL(baseURL).host, secrets, null);
  } catch {
    return null;
  }
}

function publicAPIAccount(profile) {
  return {
    id: profile.id,
    name: safeLabel(profile.name, [profile.key], 'Codex API'),
    providerID: profile.providerID,
    source: profile.source,
    endpointHost: endpointHost(profile.baseURL, [profile.key])
  };
}

function managedProviderID(id) {
  return `${storageName}-${id.replaceAll('-', '')}`;
}

function readAPIProfiles(directory) {
  const raw = readRegularFile(join(directory, 'credentials.json'));
  if (raw === null) return [];
  const profiles = JSON.parse(raw.toString('utf8'));
  if (!Array.isArray(profiles) || profiles.some(profile => typeof profile?.id !== 'string' || !uuidPattern.test(profile.id)
    || profile.id !== profile.id.toLowerCase()
    || profile.providerID !== managedProviderID(profile.id) || !['openAI', 'custom', 'ccSwitch'].includes(profile.source)
    || !profile.key || apiKey(profile.key) !== profile.key || typeof profile.baseURL !== 'string'
    || apiEndpoint(profile.baseURL) !== profile.baseURL || containsSecret(decodeURIComponent(profile.baseURL), [profile.key])
    || (profile.model != null && (modelName(profile.model) !== profile.model || containsSecret(profile.model, [profile.key]))))
    || new Set(profiles.map(profile => profile.id)).size !== profiles.length) {
    throw new Error('invalid API vault');
  }
  return profiles;
}

function authEnvironmentOverride(env) {
  return ['OPENAI_API_KEY', 'CODEX_API_KEY', 'CODEX_ACCESS_TOKEN']
    .map(name => env[name]).find(value => typeof value === 'string' && value.trim());
}

function readCodexSystemSettings(directory) {
  return ['config.toml', 'requirements.toml']
    .map(name => parseCodexConfig(readRegularFile(join(directory, name))?.toString('utf8') ?? ''));
}

function loginMethod(...configs) {
  const source = configs.find(config => config.get('forced_login_method') !== undefined);
  return source ? source.string('forced_login_method') || 'unknown' : null;
}

function officialSubscriptionEndpoint(baseURL, chatGPTBase) {
  return (!baseURL || baseURL.replace(/\/+$/, '') === `${officialChatGPTBase}/codex`)
    && (!chatGPTBase || chatGPTBase.replace(/\/+$/, '') === officialChatGPTBase);
}

function safeSubscriptionDefaults(config) {
  const routeKeys = ['openai_base_url', 'base_url', 'chatgpt_base_url'];
  if (routeKeys.some(key => config.get(key) !== undefined && !config.string(key))) return false;
  const overrides = ['base_url', 'env_key', 'experimental_bearer_token'];
  return officialSubscriptionEndpoint(config.string('openai_base_url') || config.string('base_url'),
    config.string('chatgpt_base_url')) && config.get('experimental_bearer_token') === undefined
    && !overrides.some(key => config.get('model_providers', 'openai', key) !== undefined);
}

function authInspection(codexHome, salt, env, profiles, [system, managed]) {
  const configRaw = readRegularFile(join(codexHome, 'config.toml'));
  const config = parseCodexConfig(configRaw?.toString('utf8') ?? '');
  const settings = (...path) => config.get(...path) === undefined ? system : config;
  const get = (...path) => settings(...path).get(...path);
  const string = (...path) => settings(...path).string(...path);
  const storeMode = credentialStoreMode(managed.get('cli_auth_credentials_store') !== undefined
    ? managed : settings('cli_auth_credentials_store'));
  const forcedLogin = loginMethod(managed, config, system);
  const authRaw = storeMode === 'file' ? readRegularFile(join(codexHome, 'auth.json')) : null;
  let auth = null;
  try { auth = authRaw === null ? null : JSON.parse(authRaw.toString('utf8')); } catch {}
  const selectedProfile = string('profile');
  const rootProvider = string('model_provider');
  if (get('model_provider') !== undefined && !rootProvider) throw new Error('invalid provider');
  const providerID = (selectedProfile && string('profiles', selectedProfile, 'model_provider')) || rootProvider || 'openai';
  const providerField = key => string('model_providers', providerID, key);
  const baseURL = providerField('base_url')
    || (providerID === 'openai' ? string('openai_base_url') || env.OPENAI_BASE_URL : null) || string('base_url');
  const chatGPTBase = string('chatgpt_base_url');
  const environmentKey = authEnvironmentOverride(env);
  const bearer = providerField('experimental_bearer_token') || string('experimental_bearer_token');
  const providerKey = env[providerField('env_key')];
  const secrets = [auth?.OPENAI_API_KEY, bearer, environmentKey, providerKey,
    auth?.tokens?.access_token, auth?.tokens?.id_token, auth?.tokens?.refresh_token,
    auth?.tokens?.account_id, auth?.tokens?.login_owner_id];
  const oauthFingerprint = saltedFingerprint(salt, 'codex', extractCodexIdentity(auth));
  const apiMode = providerID !== 'openai' || !officialSubscriptionEndpoint(baseURL, chatGPTBase) || bearer || environmentKey || providerKey
    || auth?.OPENAI_API_KEY || ['apikey', 'api_key'].includes(auth?.auth_mode);
  const subscription = !apiMode && !env.OPENAI_BASE_URL && get('profile') === undefined && (!forcedLogin || forcedLogin === 'chatgpt')
    && storeMode === 'file' && Boolean(oauthFingerprint);
  let activeAPI = null;
  if (apiMode) {
    const usesSavedKey = get('model_providers', providerID, 'requires_openai_auth')?.trim().match(/^true\s*(?:#.*)?$/)
      && providerField('wire_api') === 'responses' && !providerField('env_key') && !environmentKey && !bearer;
    const saved = usesSavedKey ? profiles.find(p => p.providerID === providerID && p.baseURL === apiEndpoint(baseURL)
      && p.key === auth?.OPENAI_API_KEY) : null;
    const shownProvider = /^[a-z0-9_.-]{1,96}$/i.test(providerID) && !['.', '..'].includes(providerID)
      ? safeLabel(providerID, secrets, 'external', 96) : 'external';
    const endpoint = baseURL || chatGPTBase || (providerID === 'openai' ? officialAPIBase : null);
    const host = endpointHost(endpoint, secrets);
    const defaultName = providerID === 'openai' && host === 'api.openai.com' ? 'OpenAI API' : 'Codex API';
    activeAPI = saved ? publicAPIAccount(saved) : {
      id: `external-${saltedFingerprint(salt, 'codex-api-route', `${providerID}:${endpoint || ''}`)}`,
      providerID: shownProvider,
      name: safeLabel(providerField('name'), secrets, /sub2api/i.test(`${providerID} ${host}`) ? 'Sub2API' : defaultName),
      source: 'external',
      endpointHost: host
    };
  }
  return {
    config, configRaw, storeMode, auth, authRaw, activeAPI, subscription, oauthFingerprint, providerID,
    currentModel: string('model'),
    hasProfileOverride: get('profile') !== undefined, environmentKey, forcedLogin,
    safeSubscriptionDefault: safeSubscriptionDefaults(system) && safeSubscriptionDefaults(managed)
  };
}

function renderRouteConfig(config, profile, model) {
  const rootReplaced = new Set([
    'model_provider', 'model', 'openai_base_url', 'chatgpt_base_url', 'base_url', 'wire_api', 'experimental_bearer_token'
  ]);
  const ending = config.rows[0]?.raw.includes('\r\n') ? '\r\n' : '\n';
  const route = [`model_provider = ${JSON.stringify(profile?.providerID ?? 'openai')}`];
  if (model) route.push(`model = ${JSON.stringify(model)}`);
  const lines = [...route.map(line => `${line}${ending}`)];
  for (const row of config.rows) {
    if (row.root && row.path.length === 1 && rootReplaced.has(row.path[0])) continue;
    if (row.path[0] === 'model_providers' && managedProviderPattern.test(row.path[1] ?? '')) continue;
    lines.push(row.raw);
  }
  let rendered = lines.join('');
  if (profile) {
    const fields = [
      '', `[model_providers.${profile.providerID}]`, 'name = "Fill API"',
      `base_url = ${JSON.stringify(profile.baseURL)}`, 'wire_api = "responses"', 'requires_openai_auth = true', ''
    ];
    if (!rendered.endsWith('\n')) rendered += ending;
    rendered += fields.join(ending);
  }
  return Buffer.from(rendered, 'utf8');
}

async function defaultRequestAPIKey(host) {
  const executable = join(dirname(fileURLToPath(import.meta.url)), '..', 'Helpers',
    'FillAccountHelper.app', 'Contents', 'MacOS', 'FillAccountHelper');
  if (!existsSync(executable)) return null;
  try {
    const { stdout } = await execFileAsync(executable, ['--prompt-codex-api-key', host], {
      timeout: 120_000, maxBuffer: 16_384, encoding: 'utf8'
    });
    return apiKey(stdout);
  } catch {
    return null;
  }
}

function ccSwitchProfile(row, salt, currentID) {
  if (typeof row.id !== 'string' || !row.id) return null;
  try {
    const data = JSON.parse(row.settings_config);
    if (typeof data.auth === 'string') data.auth = JSON.parse(data.auth);
    const config = parseCodexConfig(typeof data.config === 'string' ? data.config : '');
    if (config.get('profile') !== undefined || config.get('model_providers') !== undefined) return null;
    const providerIDs = new Set(config.rows.filter(row => row.path[0] === 'model_providers' && row.path[1]).map(row => row.path[1]));
    const providerID = config.string('model_provider') || (providerIDs.size === 1 ? [...providerIDs][0] : null);
    if (!providerID && providerIDs.size > 1) return null;
    const field = key => providerID ? config.string('model_providers', providerID, key) : null;
    const bearer = field('experimental_bearer_token') || config.string('experimental_bearer_token');
    const key = apiKey(bearer || data.auth?.OPENAI_API_KEY || data.env?.OPENAI_API_KEY || data.OPENAI_API_KEY);
    const secrets = [key, bearer, data.auth?.OPENAI_API_KEY, data.env?.OPENAI_API_KEY, data.OPENAI_API_KEY,
      data.auth?.tokens?.access_token,
      data.auth?.tokens?.id_token, data.auth?.tokens?.refresh_token];
    const wireAPI = field('wire_api') || config.string('wire_api');
    const baseURL = apiEndpoint(field('base_url') || config.string('base_url') || config.string('openai_base_url')
      || data.env?.OPENAI_BASE_URL || data.OPENAI_BASE_URL
      || ((!providerID || providerID === 'openai') ? officialAPIBase : ''));
    if (!key || !baseURL || containsSecret(decodeURIComponent(baseURL), secrets)
      || (wireAPI && wireAPI !== 'responses')) return null;
    const model = modelName(config.string('model'));
    return {
      id: createHmac('sha256', salt).update(`cc-switch:${row.id}`).digest('hex').slice(0, 32),
      name: safeLabel(row.name, secrets, 'CC Switch 供应商'),
      endpointHost: endpointHost(baseURL, secrets) ?? 'Codex API',
      isCurrent: typeof currentID === 'string' ? row.id === currentID : row.is_current === 1,
      key,
      baseURL,
      model: model && !containsSecret(model, secrets) ? model : null
    };
  } catch {
    return null;
  }
}

async function readCCSwitchProfiles(dir, salt, runCommand) {
  const database = join(dir, 'cc-switch.db');
  if (!existsSync(database)) return null;
  const prefix = 'PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; ';
  const read = query => runCommand('/usr/bin/sqlite3',
    ['-readonly', '-safe', '-init', '/dev/null', '-batch', '-bail', '-json', database, prefix + query],
    { timeoutMs: 5000, cwd: dir });
  // Some 4.x profiles refer to an account managed by CC Switch, not an
  // OPENAI_API_KEY. Project just the binding kind and a local grouping key.
  // No OAuth payload, raw account ID or managed settings leave SQLite.
  const optional = new Set(['sort_index', 'is_current', 'meta', 'category']);
  let rows;
  for (;;) {
    const meta = optional.has('meta') ? "CASE WHEN json_valid(meta) THEN meta ELSE '{}' END" : "'{}'";
    const managed = "(json_extract(" + meta + ", '$.authBinding.source') = 'managed_account' " +
      "AND json_extract(" + meta + ", '$.authBinding.authProvider') = 'codex_oauth')";
    const binding = "NULLIF(json_extract(" + meta + ", '$.authBinding.accountId'), '')";
    const grouping = "CASE WHEN " + managed + " AND " + binding + " IS NOT NULL THEN 'binding:' || " +
      binding + " ELSE 'row:' || id END";
    const columns = [
      'id', 'name', optional.has('is_current') ? 'is_current' : '0 AS is_current',
      optional.has('category') ? "category = 'official' AS official" : '0 AS official',
      managed + ' AS managed',
      'MIN(id) OVER (PARTITION BY ' + grouping + ') AS group_key',
      "CASE WHEN " + managed + " THEN '{}' ELSE settings_config END AS settings_config"
    ];
    const order = optional.has('sort_index') ? 'COALESCE(sort_index, 2147483647), name, id' : 'name, id';
    const result = await read("SELECT " + columns.join(', ') + " FROM providers WHERE app_type = 'codex' ORDER BY " + order + ";");
    if (result.code === 0) {
      rows = result.stdout.trim() ? JSON.parse(result.stdout) : [];
      break;
    }
    const missing = /no such column: (sort_index|is_current|meta|category)\b/i.exec(result.stderr)?.[1];
    if (!missing || !optional.delete(missing)) throw new Error('unable to read CC Switch database');
  }
  const settings = readJSON(join(dir, 'settings.json'));
  const requested = settings?.currentProviderCodex ?? settings?.current_provider_codex;
  const currentID = rows.some(row => row.id === requested) ? requested : null;
  const result = new Map();
  for (const row of rows) {
    if (!row.id || typeof row.id !== 'string') continue;
    const profile = row.managed ? null : ccSwitchProfile(row, salt, currentID);
    if (profile) {
      result.set(profile.id, profile);
      continue;
    }
    if (!row.managed && !officialLogin(row)) continue;
    const id = createHmac('sha256', salt).update('cc-switch-login:' + row.group_key).digest('hex').slice(0, 32);
    const isCurrent = currentID ? row.id === currentID : row.is_current === 1;
    if (result.has(id) && !isCurrent) continue;
    result.set(id, {
      id, name: safeLabel(row.name, [], 'OpenAI'), endpointHost: 'OpenAI',
      kind: 'openai', isCurrent
    });
  }
  return Array.from(result.values());
}

function officialLogin(row) {
  if (!row.official) return false;
  try {
    const data = JSON.parse(row.settings_config || '{}');
    // Never turn a malformed or unsupported API profile into an OAuth link.
    if (!data || data.auth?.OPENAI_API_KEY || data.OPENAI_API_KEY || data.env?.OPENAI_API_KEY) return false;
    if (typeof data.auth === 'string' && data.auth.trim()) return false;
    if (typeof data.config === 'string' && /experimental_bearer_token|base_url|model_provider/.test(data.config)) return false;
    return true;
  } catch { return false; }
}

export function extractAntigravityIdentity(statusOutput) {
  const text = String(statusOutput || '');
  const match = text.match(/Signed in as\s+([^\s(]+)/i);
  if (match && match[1]) return match[1].trim().toLowerCase();
  return null;
}

export function parseCodexRateLimitResponse(response, observedAtMs = Date.now()) {
  const bucket = response?.rateLimitsByLimitId?.codex ?? response?.rateLimits;
  if (!bucket || typeof bucket !== 'object') return null;
  const windows = [bucket.primary, bucket.secondary].filter(Boolean);
  const extract = (targetMins) => {
    const match = windows.find(w => w?.windowDurationMins === targetMins);
    if (!match || typeof match.usedPercent !== 'number' || !Number.isFinite(match.usedPercent)) return null;
    const used = Math.min(Math.max(match.usedPercent, 0), 100);
    const resetsAt = typeof match.resetsAt === 'number' && match.resetsAt > 0
      ? new Date(match.resetsAt * 1000).toISOString()
      : null;
    return {
      remainingPercent: Math.round((100 - used) * 100) / 100,
      resetsAt,
      observedAt: new Date(observedAtMs).toISOString()
    };
  };
  const fiveHour = extract(300);
  const weekly = extract(10080);
  if (!fiveHour && !weekly) return null;
  const plan = planTitle(bucket.planType);
  return {
    ...(plan ? { plan } : {}),
    fiveHour,
    weekly,
    updatedAt: new Date(observedAtMs).toISOString()
  };
}

export function parseAntigravityUsageResponse(result, observedAtMs = Date.now()) {
  if (!result || result.status !== 'SUCCESS' || result.command?.name !== 'usage') return null;
  const pools = new Map();
  const observedIso = new Date(observedAtMs).toISOString();
  for (const group of result.command?.data?.groups ?? []) {
    for (const bucket of group?.buckets ?? []) {
      const match = typeof bucket?.id === 'string' && bucket.id.match(/^([a-z0-9-]+)-(5h|weekly)$/);
      const fraction = bucket?.remaining_fraction;
      if (!match || match[2] !== bucket.window || !Number.isFinite(fraction) || fraction < 0 || fraction > 1) continue;
      const [, id, kind] = match;
      const pool = pools.get(id) ?? { id, fiveHour: null, weekly: null };
      const remainingPercent = Math.round(fraction * 10000) / 100;
      const resetMs = Date.parse(bucket.reset_time || '');
      pool[kind === '5h' ? 'fiveHour' : 'weekly'] = {
        remainingPercent,
        resetsAt: Number.isFinite(resetMs) && resetMs > 0 ? new Date(resetMs).toISOString() : null,
        observedAt: observedIso
      };
      pools.set(id, pool);
    }
  }
  if (pools.size === 0) return null;
  return {
    pools: [...pools.values()],
    updatedAt: observedIso
  };
}

export function formatAntigravityAccountQuotaSnapshot(result, observedAtMs = Date.now()) {
  const reading = parseAntigravityUsageResponse(result, observedAtMs);
  if (!reading) return null;
  const normalizedPools = [];
  for (const pool of reading.pools) {
    const family = pool.id === 'gemini' ? 'gemini' : (/^(3p|claude-gpt)$/i.test(pool.id) ? '3p' : null);
    if (!family) continue;
    const entry = { id: family };
    if (pool.fiveHour) {
      entry.fiveHour = {
        remainingPercent: pool.fiveHour.remainingPercent,
        usedPercent: Math.round((100 - pool.fiveHour.remainingPercent) * 100) / 100,
        resetsAt: pool.fiveHour.resetsAt,
        observedAt: pool.fiveHour.observedAt
      };
    }
    if (pool.weekly) {
      entry.weekly = {
        remainingPercent: pool.weekly.remainingPercent,
        usedPercent: Math.round((100 - pool.weekly.remainingPercent) * 100) / 100,
        resetsAt: pool.weekly.resetsAt,
        observedAt: pool.weekly.observedAt
      };
    }
    if (entry.fiveHour || entry.weekly) normalizedPools.push(entry);
  }
  if (!normalizedPools.length) return null;
  return {
    schemaVersion: 1,
    updatedAt: reading.updatedAt,
    pools: ['gemini', '3p'].flatMap(id => normalizedPools.filter(p => p.id === id))
  };
}

export function writeDirectAntigravityQuota(bridgeDir, result, errorCode = null, observedAtMs = Date.now()) {
  const outputPath = join(bridgeDir, 'antigravity-account-quota.json');
  const statusPath = join(bridgeDir, 'antigravity-account-quota-status.json');
  mkdirSync(bridgeDir, { recursive: true, mode: 0o700 });
  if (result) {
    const snapshot = formatAntigravityAccountQuotaSnapshot(result, observedAtMs);
    if (snapshot) {
      atomicJSON(outputPath, snapshot);
      try { unlinkSync(statusPath); } catch {}
      return snapshot;
    }
    errorCode = errorCode || 'invalid';
  }
  if (errorCode) {
    atomicJSON(statusPath, {
      schemaVersion: 1,
      attemptedAt: new Date(observedAtMs).toISOString(),
      reason: errorCode
    });
  }
  return null;
}

function classifyResetStatus(remainingPercent) {
  if (typeof remainingPercent !== 'number' || !Number.isFinite(remainingPercent)) return 'pending_refresh';
  if (remainingPercent <= 0.5) return 'exhausted';
  if (remainingPercent < 15) return 'critical';
  if (remainingPercent < 40) return 'tight';
  return 'ok';
}

function makeResetEntry(id, agent, pool, windowCode, remainingPercent, resetsAtISO, nowMs) {
  let countdownSeconds = null;
  if (typeof resetsAtISO === 'string') {
    const ms = Date.parse(resetsAtISO);
    if (Number.isFinite(ms) && ms > nowMs) {
      countdownSeconds = Math.max(0, Math.round((ms - nowMs) / 1000));
    }
  }
  return {
    id,
    agent,
    pool,
    window: windowCode,
    remainingPercent: typeof remainingPercent === 'number' && Number.isFinite(remainingPercent) ? remainingPercent : null,
    status: classifyResetStatus(remainingPercent),
    resetsAt: typeof resetsAtISO === 'string' ? resetsAtISO : null,
    countdownSeconds
  };
}

function findNewestAppStatus(home, explicitStateDir = null) {
  const candidates = [];
  if (explicitStateDir) candidates.push(join(explicitStateDir, 'status.json'));
  const containersDir = join(home, 'Library', 'Containers');
  if (existsSync(containersDir)) {
    try {
      for (const entry of readdirSync(containersDir)) {
        const appSupport = join(containersDir, entry, 'Data', 'Library', 'Application Support');
        if (!existsSync(appSupport)) continue;
        try {
          for (const storeDir of readdirSync(appSupport)) {
            const candidate = join(appSupport, storeDir, 'status.json');
            if (existsSync(candidate)) candidates.push(candidate);
          }
        } catch {}
      }
    } catch {}
  }
  const directAppSupport = join(home, 'Library', 'Application Support', 'Fill', 'status.json');
  if (existsSync(directAppSupport)) candidates.push(directAppSupport);

  let best = null;
  let bestMs = -1;
  for (const candidate of candidates) {
    if (!existsSync(candidate)) continue;
    const parsed = readJSON(candidate);
    if (!parsed || typeof parsed !== 'object') continue;
    if (!Array.isArray(parsed.resets) || typeof parsed.updatedAt !== 'string') continue;
    const ts = Date.parse(parsed.updatedAt);
    const mtime = (() => { try { return statSync(candidate).mtimeMs; } catch { return 0; } })();
    const score = Number.isFinite(ts) ? ts : mtime;
    if (score > bestMs) {
      bestMs = score;
      best = parsed;
    }
  }
  return best;
}

export function formatStatusMarkdown(snapshot) {
  const tz = snapshot.timezone || Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  const fmt = iso => {
    if (!iso) return '待上报';
    const d = new Date(iso);
    if (Number.isNaN(d.getTime())) return iso;
    return d.toLocaleString('zh-CN', {
      timeZone: tz,
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
      hour: '2-digit',
      minute: '2-digit',
      hour12: false
    });
  };
  const lines = [
    '# 盏 · Fill · AI 实时进度与额度重置',
    '',
    `- 更新时间：${fmt(snapshot.updatedAt)}`,
    `- 时区：${tz}`,
    `- 当前概览：${snapshot.liveSummary || '当前暂无活跃中的本地编程 Agent。'}`,
    '',
    '## 当前 Agent 进度',
    ''
  ];
  const agents = Array.isArray(snapshot.agents) ? snapshot.agents : [];
  if (!agents.length) {
    lines.push('当前暂无已接入的本地编程 Agent 活动记录。');
  } else {
    for (const item of agents) {
      const ws = item.workspace ? ` [${item.workspace}]` : '';
      const title = item.taskTitle ? ` · ${item.taskTitle}` : '';
      const detail = item.latestDetail ? `（${item.latestDetail}）` : '';
      lines.push(`- **${item.agent}**${ws}：${item.stage || item.state || '待命中'}${title}${detail}`);
    }
  }
  lines.push('', '## 额度重置时间', '');
  const resets = Array.isArray(snapshot.resets) ? snapshot.resets : [];
  const nowMs = Date.now();
  const futureResets = resets.filter(item => !item.resetsAt || Date.parse(item.resetsAt) > nowMs);
  if (!futureResets.length) {
    lines.push('当前暂无可核对的未来重置时间。');
  } else {
    for (const item of futureResets) {
      const pct = typeof item.remainingPercent === 'number' ? `${Math.round(item.remainingPercent)}%` : '待更新';
      const title = !item.pool || item.pool === 'Default'
        ? `${item.agent} ${item.window} 额度重置`
        : `${item.agent} ${item.pool} ${item.window} 额度重置`;
      lines.push(`- **${title}**：剩余 ${pct} · 重置时间 ${fmt(item.resetsAt)}`);
    }
  }
  return `${lines.join('\n')}\n`;
}

export function formatStatusText(snapshot) {
  const agents = Array.isArray(snapshot.agents) ? snapshot.agents : [];
  const resets = Array.isArray(snapshot.resets) ? snapshot.resets : [];
  const lines = [`盏 · Fill 实时进度：${snapshot.liveSummary || '当前暂无活跃中的本地编程 Agent。'}`];
  for (const item of agents.slice(0, 6)) {
    const ws = item.workspace ? ` [${item.workspace}]` : '';
    const title = item.taskTitle ? ` · ${item.taskTitle}` : '';
    lines.push(`- ${item.agent}${ws}：${item.stage || item.state || '待命中'}${title}`);
  }
  const nowMs = Date.now();
  const activeResets = resets.filter(r => r.resetsAt && Date.parse(r.resetsAt) > nowMs);
  if (activeResets.length) {
    lines.push('', '额度重置：');
    const tz = snapshot.timezone || Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
    for (const r of activeResets) {
      const pct = typeof r.remainingPercent === 'number' ? `${Math.round(r.remainingPercent)}%` : '待更新';
      const t = new Date(r.resetsAt).toLocaleString('zh-CN', {
        timeZone: tz,
        month: 'numeric',
        day: 'numeric',
        hour: '2-digit',
        minute: '2-digit',
        hour12: false
      });
      const title = !r.pool || r.pool === 'Default' ? `${r.agent} ${r.window}` : `${r.agent} ${r.pool} ${r.window}`;
      lines.push(`- ${title}：${t}（余 ${pct}）`);
    }
  }
  return lines.join('\n');
}

export function exportFillStatusToHome({
  home = homedir(),
  stateDir = null,
  bridgeDir = null,
  nowMs = Date.now()
} = {}) {
  const resolvedBridge = bridgeDir || join(home, '.fill', 'agent-bridge');
  const outDir = join(home, '.fill');
  mkdirSync(outDir, { recursive: true, mode: 0o700 });

  const appStatus = findNewestAppStatus(home, stateDir);
  const agyDirect = readJSON(join(resolvedBridge, 'antigravity-account-quota.json'));
  const timezone = appStatus?.timezone || Intl.DateTimeFormat().resolvedOptions().timeZone || 'Asia/Shanghai';

  const resetMap = new Map();
  if (Array.isArray(appStatus?.resets)) {
    for (const item of appStatus.resets) {
      if (item && typeof item.id === 'string') {
        resetMap.set(item.id, makeResetEntry(
          item.id,
          item.agent,
          item.pool || 'Default',
          item.window,
          item.remainingPercent,
          item.resetsAt,
          nowMs
        ));
      }
    }
  }

  // Merge direct Antigravity quota snapshot so resets are fresh even if the GUI app is closed.
  if (agyDirect && Array.isArray(agyDirect.pools)) {
    for (const pool of agyDirect.pools) {
      const poolName = pool.id === 'gemini' ? 'Gemini' : 'Claude / GPT';
      if (pool.fiveHour) {
        const id = `antigravity:${pool.id}:5h`;
        resetMap.set(id, makeResetEntry(id, 'Antigravity', poolName, '5h', pool.fiveHour.remainingPercent, pool.fiveHour.resetsAt, nowMs));
      }
      if (pool.weekly) {
        const id = `antigravity:${pool.id}:7d`;
        resetMap.set(id, makeResetEntry(id, 'Antigravity', poolName, '7d', pool.weekly.remainingPercent, pool.weekly.resetsAt, nowMs));
      }
    }
  }

  const agents = Array.isArray(appStatus?.agents) ? appStatus.agents : [];
  const activeAgents = agents.filter(a => ['running', 'waiting_for_approval', 'waiting_for_input'].includes(a.state));
  const needsAttentionCount = agents.filter(a => a.needsAttention === true || a.state === 'waiting_for_approval' || a.state === 'waiting_for_input').length;
  const liveSummary = appStatus?.liveSummary || (
    activeAgents.length
      ? activeAgents.slice(0, 4).map(a => `${a.agent} ${a.stage || '进行中'}${a.workspace ? `（${a.workspace}）` : ''}`).join('；')
      : (agents.length ? `${[...new Set(agents.map(a => a.agent))].sort().join('、')} 当前均在待命。` : '当前暂无活跃中的本地编程 Agent。')
  );

  const snapshot = {
    schemaVersion: 2,
    updatedAt: new Date(nowMs).toISOString(),
    timezone,
    autoSyncTarget: appStatus?.autoSyncTarget || 'off',
    autoSyncScope: appStatus?.autoSyncScope || 'urgent_only',
    liveSummary,
    activeCount: activeAgents.length,
    needsAttentionCount,
    agents,
    resets: [...resetMap.values()]
  };

  atomicWriteFile(join(outDir, 'status.json'), `${JSON.stringify(snapshot, null, 2)}\n`, 0o600);
  atomicWriteFile(join(outDir, 'resets.md'), formatStatusMarkdown(snapshot), 0o600);
  return snapshot;
}

async function createAppleReminder(entry) {
  if (!entry || !entry.resetsAt) return false;
  const resetDate = new Date(entry.resetsAt);
  if (Number.isNaN(resetDate.getTime()) || resetDate.getTime() <= Date.now()) return false;
  const title = !entry.pool || entry.pool === 'Default'
    ? `${entry.agent} ${entry.window} 额度重置`
    : `${entry.agent} ${entry.pool} ${entry.window} 额度重置`;
  const pct = typeof entry.remainingPercent === 'number' ? `${Math.round(entry.remainingPercent)}%` : '待更新';
  const body = `当前剩余 ${pct}，来源 盏 · Fill`;
  const epochSeconds = Math.floor(resetDate.getTime() / 1000);
  const script = [
    'on run argv',
    '  set rTitle to item 1 of argv',
    '  set rBody to item 2 of argv',
    '  set rEpoch to (item 3 of argv) as integer',
    '  set baseDate to date "Thursday, January 1, 1970 at 00:00:00"',
    '  set tzOffset to (time to GMT)',
    '  set targetDate to baseDate + rEpoch + tzOffset',
    '  tell application "Reminders"',
    '    make new reminder with properties {name:rTitle, body:rBody, remind me date:targetDate}',
    '  end tell',
    'end run'
  ].join('\n');
  const res = await defaultRunCommand('/usr/bin/osascript', ['-e', script, title, body, String(epochSeconds)], { timeoutMs: 8000 });
  return res.code === 0;
}

async function drainReminderSyncRequests({ home = homedir(), stateDir = null, snapshot = null } = {}) {
  const dedupPath = join(home, '.fill', 'reminders-synced.json');
  const seen = new Set(Array.isArray(readJSON(dedupPath)) ? readJSON(dedupPath) : []);
  const pendingEntries = [];

  if (stateDir) {
    const reqPath = join(stateDir, 'reminder-sync-requests.json');
    if (existsSync(reqPath)) {
      const requested = readJSON(reqPath);
      try { unlinkSync(reqPath); } catch {}
      if (Array.isArray(requested)) {
        for (const item of requested) pendingEntries.push({ entry: item, force: true });
      }
    }
  }

  if (snapshot && snapshot.autoSyncTarget === 'reminders' && Array.isArray(snapshot.resets)) {
    const nowMs = Date.now();
    for (const item of snapshot.resets) {
      if (!item?.resetsAt) continue;
      const ms = Date.parse(item.resetsAt);
      if (!Number.isFinite(ms) || ms <= nowMs) continue;
      if (snapshot.autoSyncScope !== 'all_windows' && (typeof item.remainingPercent !== 'number' || item.remainingPercent >= 20)) continue;
      const key = `${item.id}|${Math.floor(ms / 60000)}`;
      if (!seen.has(key)) pendingEntries.push({ entry: item, force: false, key });
    }
  }

  let changed = false;
  for (const job of pendingEntries) {
    const ok = await createAppleReminder(job.entry);
    if (ok && job.key) {
      seen.add(job.key);
      changed = true;
    }
  }
  if (changed) {
    atomicWriteFile(dedupPath, `${JSON.stringify([...seen].slice(-120))}\n`, 0o600);
  }
}

export function saveCodexSnapshotMonotonic(codexVaultDir, fingerprint, rawAuthText, parsedAuth) {
  if (!fingerprintPattern.test(fingerprint)) return false;
  const targetPath = join(codexVaultDir, `${fingerprint}.json`);
  const incomingEpoch = parseRefreshEpoch(parsedAuth);
  if (existsSync(targetPath)) {
    const existing = readJSON(targetPath);
    const existingEpoch = parseRefreshEpoch(existing);
    if (existingEpoch > 0 && incomingEpoch < existingEpoch) {
      return false;
    }
  }
  atomicWriteFile(targetPath, rawAuthText, 0o600);
  return true;
}

export function listVaultFingerprints(codexVaultDir) {
  if (!existsSync(codexVaultDir)) return [];
  return readdirSync(codexVaultDir)
    .filter(name => name.endsWith('.json'))
    .map(name => name.slice(0, -5))
    .filter(fp => fingerprintPattern.test(fp))
    .sort();
}

function locateBinary(command, home = homedir()) {
  const paths = ['/opt/homebrew/bin', join(home, '.local', 'bin'), '/usr/local/bin'];
  if (command === 'codex') {
    paths.unshift('/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS');
    paths.push('/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin');
  }
  for (const dir of paths) {
    const candidate = join(dir, command);
    try {
      accessSync(candidate, constants.X_OK);
      if (statSync(candidate).isFile()) return candidate;
    } catch {
      continue;
    }
  }
  return null;
}

async function defaultRunCommand(cmd, args, { timeoutMs = 15_000, cwd = homedir(), env = undefined } = {}) {
  try {
    const { stdout, stderr } = await execFileAsync(cmd, args, {
      cwd,
      env: env ? { ...process.env, ...env } : process.env,
      timeout: timeoutMs,
      encoding: 'utf8',
      maxBuffer: 2 * 1024 * 1024
    });
    return { code: 0, stdout, stderr };
  } catch (error) {
    return {
      code: typeof error.code === 'number' ? error.code : 1,
      stdout: error.stdout || '',
      stderr: error.stderr || error.message || ''
    };
  }
}

const isolatedCodexEnv = codexHome => ({
  CODEX_HOME: codexHome,
  OPENAI_API_KEY: undefined,
  CODEX_API_KEY: undefined,
  CODEX_ACCESS_TOKEN: undefined,
  OPENAI_BASE_URL: undefined
});

async function defaultQueryCodexQuota(codexBin, codexHomeDir, { timeoutMs = 10_000 } = {}) {
  return new Promise((resolve) => {
    let settled = false;
    const finish = (value) => {
      if (settled) return;
      settled = true;
      resolve(value);
    };
    const child = spawn(codexBin, ['app-server', '--listen', 'stdio://'], {
      cwd: codexHomeDir,
      env: { ...process.env, ...isolatedCodexEnv(codexHomeDir) },
      stdio: ['pipe', 'pipe', 'ignore']
    });
    const rl = createInterface({ input: child.stdout, crlfDelay: Infinity });
    const pending = new Map();
    let seq = 0;

    const cleanup = () => {
      rl.close();
      try { child.stdin.destroy(); } catch {}
      try { child.kill(); } catch {}
    };

    const overallTimer = setTimeout(() => {
      cleanup();
      finish(null);
    }, timeoutMs);

    child.on('error', () => {
      clearTimeout(overallTimer);
      cleanup();
      finish(null);
    });

    rl.on('line', (line) => {
      let msg;
      try { msg = JSON.parse(line); } catch { return; }
      if (pending.has(msg?.id)) {
        const entry = pending.get(msg.id);
        pending.delete(msg.id);
        if (msg.error) entry.reject(new Error('rpc-error'));
        else entry.resolve(msg.result);
      }
    });

    const ask = (method, params) => new Promise((res, rej) => {
      const id = ++seq;
      pending.set(id, { resolve: res, reject: rej });
      try {
        child.stdin.write(`${JSON.stringify({ id, method, params })}\n`);
      } catch (err) {
        pending.delete(id);
        rej(err);
      }
    });

    (async () => {
      try {
        await ask('initialize', { clientInfo: { name: 'fill', title: 'Fill', version: '1.0' } });
        child.stdin.write(`${JSON.stringify({ method: 'initialized' })}\n`);
        const raw = await ask('account/rateLimits/read', undefined);
        clearTimeout(overallTimer);
        cleanup();
        finish(parseCodexRateLimitResponse(raw));
      } catch {
        clearTimeout(overallTimer);
        cleanup();
        finish(null);
      }
    })();
  });
}

async function defaultDetectProcesses() {
  const res = await defaultRunCommand('/bin/ps', ['-axo', 'pid=,comm=,args='], { timeoutMs: 4000 });
  const lines = res.stdout.split('\n').map(l => l.trim()).filter(Boolean);
  let codexDesktopRunning = false;
  let codexActiveCLI = 0;
  let antigravityDesktopRunning = false;
  let antigravityActiveCLI = 0;

  for (const line of lines) {
    if (line.includes('fill-account-helper') || line.includes(storageName + '-account-helper')) continue;
    if (/\/Applications\/ChatGPT\.app\/Contents\/MacOS\/ChatGPT\b/.test(line) || /Codex \(Aperitif\)/.test(line)) {
      codexDesktopRunning = true;
    }
    if (/\bcodex\s+(exec|review|resume)\b/.test(line)) {
      codexActiveCLI += 1;
    }
    if (/\/Applications\/Antigravity\.app\/Contents\/MacOS\/Antigravity\b/.test(line)) {
      antigravityDesktopRunning = true;
    }
    if (/\bagy\s+(-p|--print|--resume|--continue)\b/.test(line)) {
      antigravityActiveCLI += 1;
    }
  }
  return {
    codexDesktopRunning,
    codexActiveCLI,
    antigravityDesktopRunning,
    antigravityActiveCLI
  };
}

async function defaultQuitApp(appName) {
  await defaultRunCommand('/usr/bin/osascript', ['-e', `tell application "${appName}" to quit`], { timeoutMs: 5000 });
  for (let i = 0; i < 14; i += 1) {
    await new Promise(r => setTimeout(r, 400));
    const check = await defaultRunCommand('/usr/bin/pgrep', ['-x', appName], { timeoutMs: 2000 });
    if (check.code !== 0) return true;
  }
  return false;
}

async function defaultLaunchApp(appName) {
  const result = await defaultRunCommand('/usr/bin/open', ['-a', appName], { timeoutMs: 5000 });
  return result.code === 0;
}

function acquireDirLock(lockPath, staleMs = 60_000) {
  const ownerPath = join(lockPath, 'owner.json');
  try {
    mkdirSync(lockPath, { mode: 0o700 });
  } catch (err) {
    if (err.code !== 'EEXIST') throw err;
    try {
      const info = lstatSync(lockPath);
      if (!info.isDirectory()) return false;
      const pid = readJSON(ownerPath)?.pid;
      if (Number.isSafeInteger(pid) && pid > 1) {
        try {
          process.kill(pid, 0);
          return false;
        } catch (error) {
          if (error.code !== 'ESRCH') return false;
        }
      } else if (Date.now() - info.mtimeMs <= staleMs) {
        return false;
      }
      const current = lstatSync(lockPath);
      if (info.ino !== current.ino || info.dev !== current.dev) return false;
      rmSync(lockPath, { recursive: true, force: true });
      mkdirSync(lockPath, { mode: 0o700 });
    } catch {
      return false;
    }
  }
  try {
    atomicJSON(ownerPath, { pid: process.pid });
    return true;
  } catch (error) {
    releaseDirLock(lockPath);
    throw error;
  }
}

function releaseDirLock(lockPath) {
  try {
    rmSync(lockPath, { recursive: true, force: true });
  } catch {
    // Ignore cleanup errors.
  }
}

function syncDirectory(path) {
  const fd = openSync(path, constants.O_RDONLY);
  try {
    fsyncSync(fd);
  } finally {
    closeSync(fd);
  }
}

function writeSwitchFile(path, content) {
  if (content === null) rmSync(path, { force: true });
  else atomicWriteFile(path, content);
  syncDirectory(dirname(path));
}

const versionOf = raw => raw === null ? null : createHash('sha256').update(raw).digest('hex');

function startCodexSwitchBackup(directory, pendingPath, previous, next) {
  ensurePrivateDirectory(directory);
  const backup = mkdtempSync(join(directory, 'switch-'));
  const names = ['config.toml', 'auth.json'];
  for (const [index, raw] of previous.entries()) {
    if (raw !== null) atomicWriteFile(join(backup, names[index]), raw);
  }
  const previousVersions = previous.map(versionOf);
  const nextVersions = next.map(versionOf);
  atomicJSON(join(backup, 'manifest.json'), { version: 1, previousVersions });
  syncDirectory(backup);
  syncDirectory(directory);
  atomicJSON(pendingPath, { backup: backup.split('/').at(-1), previousVersions, nextVersions });
  syncDirectory(dirname(pendingPath));
  return previousVersions;
}

function applyCodexPair(paths, bytes, write = writeSwitchFile) {
  const [configPath, authPath] = paths;
  // Avoid pairing the old bearer with the new endpoint even during the two renames.
  write(authPath, null);
  write(configPath, bytes[0]);
  write(authPath, bytes[1]);
}

function restoreCodexPair(paths, bytes) {
  const [configPath, authPath] = paths;
  writeSwitchFile(authPath, null);
  try {
    writeSwitchFile(configPath, bytes[0]);
    writeSwitchFile(authPath, bytes[1]);
  } catch {
    // Never restore a live credential alongside an unverified endpoint.
    const restoredConfig = versionOf(readRegularFile(configPath)) === versionOf(bytes[0]);
    if (restoredConfig) writeSwitchFile(authPath, bytes[1]);
    else throw new Error('unable to restore Codex config');
  }
}

function clearCodexSwitchJournal(pendingPath, backupDirectory, keepBackup = false) {
  const backup = readJSON(pendingPath)?.backup;
  rmSync(pendingPath, { force: true });
  syncDirectory(dirname(pendingPath));
  if (!keepBackup && /^switch-[a-zA-Z0-9]{6}$/.test(backup)) {
    try { rmSync(join(backupDirectory, backup), { recursive: true, force: true }); } catch {}
  }
}

function recoverCodexSwitch(paths, backupDirectory, pendingPath) {
  const pending = readRegularFile(pendingPath);
  if (pending === null) return false;
  const journal = JSON.parse(pending.toString('utf8'));
  const isPair = versions => Array.isArray(versions) && versions.length === 2
    && versions.every(value => value === null || /^[a-f0-9]{64}$/.test(value));
  if (!/^switch-[a-zA-Z0-9]{6}$/.test(journal.backup) || !isPair(journal.previousVersions)
    || !isPair(journal.nextVersions)) throw new Error('invalid switch backup');
  const backup = join(backupDirectory, journal.backup);
  const previous = ['config.toml', 'auth.json'].map(name => readRegularFile(join(backup, name)));
  if (previous.some((raw, index) => versionOf(raw) !== journal.previousVersions[index])) throw new Error('incomplete switch backup');
  const live = paths.map(path => versionOf(readRegularFile(path)));
  if (live.some((value, index) => value !== journal.previousVersions[index] && value !== journal.nextVersions[index]
    && !(index === 1 && value === null))) {
    throw new Error('Codex files were changed externally');
  }
  if (live.some((value, index) => value !== journal.previousVersions[index])) restoreCodexPair(paths, previous);
  clearCodexSwitchJournal(pendingPath, backupDirectory);
  return true;
}

function validRequest(req, now) {
  if (!req || typeof req !== 'object') return false;
  if (typeof req.id !== 'string' || !uuidPattern.test(req.id)) return false;
  if (!Number.isFinite(req.createdAt) || !Number.isFinite(req.expiresAt)) return false;
  if (req.createdAt > now + 5 || req.expiresAt <= now || req.expiresAt <= req.createdAt
    || req.expiresAt - req.createdAt > requestLifetimeSeconds + 5) return false;
  return validActions.has(req.action);
}

export function createAccountHelper(stateDir, options = {}) {
  const home = options.home || homedir();
  const codexHome = options.codexHome || process.env.CODEX_HOME || join(home, '.codex');
  const vaultDir = options.vaultDir || join(home, '.' + storageName, 'account-vault');
  const ccSwitchDir = options.ccSwitchDir || join(home, '.cc-switch');
  const systemConfigDir = options.systemConfigDir ?? '/etc/codex';
  const environment = options.environment || process.env;
  const now = options.now || nowSeconds;
  const runCommand = options.runCommand || defaultRunCommand;
  const queryCodexQuota = options.queryCodexQuota || defaultQueryCodexQuota;
  const detectProcesses = options.detectProcesses || defaultDetectProcesses;
  const quitApp = options.quitApp || defaultQuitApp;
  const launchApp = options.launchApp || defaultLaunchApp;
  const requestAPIKey = options.requestAPIKey || defaultRequestAPIKey;
  const commitSwitchFile = options.writeSwitchFile || writeSwitchFile;
  const findBinary = options.findBinary || (cmd => locateBinary(cmd, home));
  const postSwitchVerifyDelayMs = options.postSwitchVerifyDelayMs ?? 25_000;

  mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  const { salt, codexDir } = ensureVault(vaultDir, options);
  const apiDir = join(vaultDir, 'codex-api');
  ensurePrivateDirectory(apiDir);
  const returnPath = join(apiDir, 'subscription-return.json');
  const backupDirectory = join(vaultDir, 'codex-switch-backups');
  const pendingPath = join(vaultDir, `codex-switch-${saltedFingerprint(salt, 'home', codexHome)}.json`);
  const codexPaths = ['config.toml', 'auth.json'].map(name => join(codexHome, name));
  const lockPath = join(codexHome, '.' + storageName + '-switch.lock');

  const requestPath = join(stateDir, requestFileName);
  const statusPath = join(stateDir, statusFileName);
  const saved = readJSON(statusPath);
  const receipts = new Map(
    Object.entries(saved?.version === 1 ? saved.receipts ?? {} : {})
      .filter(([id, receipt]) => uuidPattern.test(id) && Number.isFinite(receipt?.updatedAt)
        && ['running', 'succeeded', 'failed', 'needs_confirmation', 'blocked_busy'].includes(receipt.state))
      .map(([id, receipt]) => [id.toLowerCase(), {
        state: receipt.state === 'running' ? 'failed' : receipt.state,
        action: validActions.has(receipt.action) ? receipt.action : null,
        fingerprint: fingerprintPattern.test(receipt.fingerprint) ? receipt.fingerprint : null,
        message: receipt.state === 'running' ? '助手已重开，请检查当前状态后重试。' : null,
        updatedAt: receipt.updatedAt
      }])
  );

  // The app consumes the one-time file immediately. A timeout and the next
  // helper start clean up replies left behind when either process exits.
  const labelPrefix = 'account-display-';
  for (const file of readdirSync(stateDir)) {
    if (file.startsWith(labelPrefix) && file.endsWith('.json') && uuidPattern.test(file.slice(labelPrefix.length, -5))) {
      try { unlinkSync(join(stateDir, file)); } catch {}
    }
  }
  const googleLabels = new Map();
  const lastPlan = new Map();
  function writeDisplayReply(id) {
    const accounts = {};
    const active = latestProbe.codexActiveFingerprint;
    const ids = new Set(latestProbe.codexVaultFingerprints);
    if (active) ids.add(active);
    for (const fp of ids) {
      if (!fingerprintPattern.test(fp)) continue;
      const record = readCodexAuthFile(active === fp ? codexPaths[1] : join(codexDir, fp + '.json'));
      if (record?.fingerprint !== fp) continue;
      const display = subscriptionDisplay(record.parsed);
      const plan = reportedPlan([lastPlan.get(fp), display?.plan]);
      if (display || plan) accounts[fp] = { provider: 'codex', email: display?.email ?? null, plan };
    }
    for (const [fp, display] of googleLabels) accounts[fp] = display;
    const file = join(stateDir, labelPrefix + id + '.json');
    atomicJSON(file, { request: id, accounts });
    setTimeout(() => { try { unlinkSync(file); } catch {} }, 30_000).unref();
  }

  let latestProbe = {
    codexActiveFingerprint: null,
    codexSubscriptionConfirmed: false,
    codexCanRestoreSubscription: false,
    activeCodexAPI: null,
    codexAPIAccounts: [],
    ccSwitchCodexCandidates: [],
    codexStoreMode: 'unknown',
    codexVaultFingerprints: listVaultFingerprints(codexDir),
    codexAccountQuotas: saved?.codexAccountQuotas ?? {},
    antigravityActiveFingerprint: saved?.antigravityActiveFingerprint ?? null,
    antigravityAccountQuotas: saved?.antigravityAccountQuotas ?? {},
    codexBusyCount: 0,
    antigravityBusyCount: 0,
    codexDesktopRunning: false,
    antigravityDesktopRunning: false,
    lastDriftWarning: null
  };

  let processing = false;
  let ccSwitchSelection = new Map();
  let verifyTimer = null;
  let lastQuotaRefreshMs = 0;

  function publish() {
    const t = now();
    for (const [id, receipt] of receipts) {
      if (receipt.state !== 'running' && t - receipt.updatedAt > receiptLifetimeSeconds) {
        receipts.delete(id);
      }
    }
    atomicJSON(statusPath, {
      version: 1,
      heartbeat: t,
      handoffVersion: 1,
      codexActiveFingerprint: latestProbe.codexActiveFingerprint,
      codexSubscriptionConfirmed: latestProbe.codexSubscriptionConfirmed,
      codexCanRestoreSubscription: latestProbe.codexCanRestoreSubscription,
      activeCodexAPI: latestProbe.activeCodexAPI,
      codexAPIAccounts: latestProbe.codexAPIAccounts,
      ccSwitchCodexCandidates: latestProbe.ccSwitchCodexCandidates,
      codexStoreMode: latestProbe.codexStoreMode,
      codexVaultFingerprints: latestProbe.codexVaultFingerprints,
      codexAccountQuotas: latestProbe.codexAccountQuotas,
      antigravityActiveFingerprint: latestProbe.antigravityActiveFingerprint,
      antigravityAccountQuotas: latestProbe.antigravityAccountQuotas,
      codexBusyCount: latestProbe.codexBusyCount,
      antigravityBusyCount: latestProbe.antigravityBusyCount,
      codexDesktopRunning: latestProbe.codexDesktopRunning,
      antigravityDesktopRunning: latestProbe.antigravityDesktopRunning,
      lastDriftWarning: latestProbe.lastDriftWarning,
      receipts: Object.fromEntries(receipts)
    });
  }

  function readCodexAuthFile(authPath) {
    try {
      const raw = readRegularFile(authPath)?.toString('utf8');
      if (!raw) return null;
      const parsed = JSON.parse(raw);
      const identity = extractCodexIdentity(parsed);
      const fingerprint = identity ? saltedFingerprint(salt, 'codex', identity) : null;
      return { authPath, raw, parsed, fingerprint };
    } catch {
      return null;
    }
  }

  function inspectCodex({ duringSwitch = false } = {}) {
    if (!duringSwitch && existsSync(pendingPath)) {
      if (!acquireDirLock(lockPath)) throw new Error('Codex switch in progress');
      try {
        recoverCodexSwitch(codexPaths, backupDirectory, pendingPath);
        latestProbe.lastDriftWarning = '已从上一次中断的切换恢复 Codex 登录与配置。';
      } catch {
        latestProbe.lastDriftWarning = '无法自动恢复 Codex 文件，私有备份已保留。';
        throw new Error('unfinished Codex switch');
      } finally {
        releaseDirLock(lockPath);
      }
    }
    const profiles = readAPIProfiles(apiDir);
    const route = authInspection(codexHome, salt, environment, profiles, readCodexSystemSettings(systemConfigDir));
    return { ...route, profiles };
  }

  function priorSubscription() {
    const prior = readJSON(returnPath);
    const snapshot = prior && (prior.version === undefined || prior.version === 1) && fingerprintPattern.test(prior.fingerprint)
      ? readCodexAuthFile(join(codexDir, `${prior.fingerprint}.json`))
      : null;
    if (snapshot?.fingerprint && snapshot.fingerprint === prior.fingerprint) {
      return { ...snapshot, model: typeof prior.model === 'string' ? prior.model : null };
    }
    return null;
  }

  function rememberSubscription(route) {
    saveCodexSnapshotMonotonic(codexDir, route.oauthFingerprint, route.authRaw, route.auth);
    const marker = { version: 1, fingerprint: route.oauthFingerprint, model: route.currentModel };
    const prior = readJSON(returnPath);
    if (prior?.version !== marker.version || prior.fingerprint !== marker.fingerprint || prior.model !== marker.model) {
      atomicJSON(returnPath, marker);
      syncDirectory(apiDir);
    }
  }

  function writeIsolatedCodexConfig(directory) {
    const [system, managed] = readCodexSystemSettings(systemConfigDir);
    const forcedLogin = loginMethod(managed, system);
    if ((forcedLogin && forcedLogin !== 'chatgpt') || !safeSubscriptionDefaults(system)
      || !safeSubscriptionDefaults(managed) || system.get('profile') !== undefined || managed.get('profile') !== undefined
      || (managed.get('cli_auth_credentials_store') !== undefined && credentialStoreMode(managed) !== 'file')) {
      return false;
    }
    atomicWriteFile(join(directory, 'config.toml'), 'cli_auth_credentials_store = "file"\nmodel_provider = "openai"\n');
    return true;
  }

  async function refreshSingleCodexAccountQuota(fp, authFilePath) {
    const codexBin = findBinary('codex');
    const auth = readCodexAuthFile(authFilePath);
    if (!codexBin || auth?.fingerprint !== fp) return null;
    const isolated = mkdtempSync(join(tmpdir(), 'tf-codex-q-'));
    try {
      chmodSync(isolated, 0o700);
      if (!writeIsolatedCodexConfig(isolated)) return null;
      atomicWriteFile(join(isolated, 'auth.json'), auth.raw);
      const reading = await queryCodexQuota(codexBin, isolated, { timeoutMs: 10_000 });
      // If codex rotated the refresh token while checking quota, save it monotonically.
      const maybeUpdated = readCodexAuthFile(join(isolated, 'auth.json'));
      if (maybeUpdated?.fingerprint === fp) {
        saveCodexSnapshotMonotonic(codexDir, fp, maybeUpdated.raw, maybeUpdated.parsed);
      }
      if (reading) {
        const { plan, ...windows } = reading;
        if (planTitle(plan)) lastPlan.set(fp, planTitle(plan));
        else lastPlan.delete(fp);
        latestProbe.codexAccountQuotas = {
          ...latestProbe.codexAccountQuotas,
          [fp]: windows
        };
      }
      return reading;
    } catch {
      return null;
    } finally {
      rmSync(isolated, { recursive: true, force: true });
    }
  }

  async function refreshAllCodexQuotas({ force = false } = {}) {
    const nowMs = Date.now();
    if (!force && nowMs - lastQuotaRefreshMs < codexQuotaRefreshIntervalMs) return;
    lastQuotaRefreshMs = nowMs;

    let route;
    try { route = inspectCodex(); } catch { return; }
    if (route.activeAPI || switchPreflight(route, false)) return;
    const fps = listVaultFingerprints(codexDir);
    const activeFp = route.subscription ? route.oauthFingerprint : null;
    if (activeFp && !fps.includes(activeFp)) {
      fps.push(activeFp);
    }

    for (const fp of fps) {
      const vaultFile = join(codexDir, `${fp}.json`);
      const sourcePath = activeFp === fp ? codexPaths[1] : vaultFile;
      await refreshSingleCodexAccountQuota(fp, sourcePath);
    }
  }

  const directBridgeDir = options.directBridgeDir || join(home, '.fill', 'agent-bridge');

  function mirrorAntigravityQuota(result, errorCode = null) {
    try { writeDirectAntigravityQuota(stateDir, result, errorCode); } catch {}
    try { writeDirectAntigravityQuota(directBridgeDir, result, errorCode); } catch {}
  }

  async function refreshActiveAntigravityQuota(activeFp) {
    const agyBin = findBinary('agy');
    if (!agyBin) return null;
    const res = await runCommand(agyBin, ['usage', '--json'], { timeoutMs: 10_000 });
    if (res.code !== 0) {
      const stderr = String(res.stderr || '');
      const reason = /\b401\b|unauthenticated|sign in|login required/i.test(stderr) ? 'signedOut'
        : /\b429\b|rate|resource_exhausted/i.test(stderr) ? 'rateLimited'
        : /timeout|timed out/i.test(stderr) ? 'timeout'
        : /ENOTFOUND|ECONN|offline|network/i.test(stderr) ? 'offline' : 'commandFailed';
      mirrorAntigravityQuota(null, reason);
      return null;
    }
    try {
      const parsed = JSON.parse(res.stdout);
      mirrorAntigravityQuota(parsed);
      const reading = parseAntigravityUsageResponse(parsed);
      if (reading && activeFp) {
        latestProbe.antigravityAccountQuotas = {
          ...latestProbe.antigravityAccountQuotas,
          [activeFp]: reading
        };
      }
      return reading;
    } catch {
      mirrorAntigravityQuota(null, 'invalid');
      return null;
    }
  }

  function refreshCodexStatus(route) {
    const codexFingerprint = route?.subscription ? route.oauthFingerprint : null;
    latestProbe = {
      ...latestProbe,
      codexActiveFingerprint: codexFingerprint,
      codexSubscriptionConfirmed: Boolean(route?.subscription),
      codexCanRestoreSubscription: Boolean(route && !route.subscription && !switchPreflight(route, false) && priorSubscription()),
      activeCodexAPI: route?.activeAPI ?? null,
      codexAPIAccounts: route?.profiles.map(publicAPIAccount) ?? latestProbe.codexAPIAccounts,
      codexStoreMode: route?.storeMode ?? 'unknown',
      codexVaultFingerprints: listVaultFingerprints(codexDir)
    };
  }

  async function probeAll({ autoCaptureCodex = true, refreshQuotas = false, refreshCodexInProbe = true } = {}) {
    let route = null;
    try { route = inspectCodex(); } catch {}
    const codexFingerprint = route?.subscription ? route.oauthFingerprint : null;
    if (autoCaptureCodex && codexFingerprint) {
      try {
        rememberSubscription(route);
      } catch {
        // Best-effort capture.
      }
    }

    let agyFingerprint = null;
    const agyBin = findBinary('agy');
    if (agyBin) {
      const statusRes = await runCommand(agyBin, ['login', '--status'], { timeoutMs: 8000 });
      if (statusRes.code === 0) {
        const identity = extractAntigravityIdentity(statusRes.stdout || statusRes.stderr);
        if (identity) {
          agyFingerprint = saltedFingerprint(salt, 'antigravity', identity);
          const email = mailbox(identity);
          const label = (statusRes.stdout || statusRes.stderr).match(/Signed in as\s+[^\s(]+\s*\(([^)\n]+)\)/i)?.[1];
          if (email) googleLabels.set(agyFingerprint, { provider: 'antigravity', email, plan: planTitle(label, true) });
        }
      }
    }

    const procs = await detectProcesses();
    refreshCodexStatus(route);
    latestProbe = {
      ...latestProbe,
      antigravityActiveFingerprint: agyFingerprint,
      codexBusyCount: procs.codexActiveCLI,
      antigravityBusyCount: procs.antigravityActiveCLI,
      codexDesktopRunning: procs.codexDesktopRunning,
      antigravityDesktopRunning: procs.antigravityDesktopRunning
    };
    publish();

    if (refreshCodexInProbe && (refreshQuotas || Date.now() - lastQuotaRefreshMs >= codexQuotaRefreshIntervalMs)) {
      await Promise.all([
        refreshAllCodexQuotas({ force: refreshQuotas }).then(() => publish()),
        agyBin ? refreshActiveAntigravityQuota(agyFingerprint).then(() => publish()) : Promise.resolve()
      ]);
      publish();
    }

    return latestProbe;
  }

  async function handleCaptureCodex() {
    const route = inspectCodex();
    if (route.storeMode !== 'file') {
      return { state: 'failed', message: '当前 Codex 登录方式暂不支持自动保存，请使用常规登录方式。' };
    }
    if (route.activeAPI) return { state: 'failed', message: '当前使用 Codex API。切回订阅后可记录登录和额度。' };
    if (!route.subscription) {
      return { state: 'failed', message: '还没检测到已登录的 Codex 账号，请点「登录添加 Codex 账号」直接登录。' };
    }
    const fingerprint = route.oauthFingerprint;
    rememberSubscription(route);
    await refreshSingleCodexAccountQuota(fingerprint, codexPaths[1]);
    await probeAll({ autoCaptureCodex: false });
    return {
      state: 'succeeded',
      fingerprint,
      message: '已记住当前登录的 Codex 账号并刷新了最新额度。'
    };
  }

  async function handleLoginAddCodex() {
    const codexBin = findBinary('codex');
    if (!codexBin) {
      return { state: 'failed', message: '未找到 Codex 组件，请确认已安装 ChatGPT / Codex。' };
    }
    // Use an isolated CODEX_HOME so adding a new OpenAI account never disturbs the currently active Codex login.
    const isolated = mkdtempSync(join(tmpdir(), 'tf-codex-login-'));
    try {
      chmodSync(isolated, 0o700);
      if (!writeIsolatedCodexConfig(isolated)) {
        return { state: 'failed', message: '当前 Codex 系统配置不支持独立登录 OpenAI 订阅。' };
      }
      const loginRes = await runCommand(codexBin, ['login'], {
        cwd: isolated,
        env: isolatedCodexEnv(isolated),
        timeoutMs: 180_000
      });
      if (loginRes.code !== 0) {
        return { state: 'failed', message: 'OpenAI 登录未完成或已取消。' };
      }
      const added = readCodexAuthFile(join(isolated, 'auth.json'));
      if (!added?.fingerprint) {
        return { state: 'failed', message: '登录已完成，但未能读取到新账号信息，请重试一次。' };
      }
      saveCodexSnapshotMonotonic(codexDir, added.fingerprint, added.raw, added.parsed);
      await refreshSingleCodexAccountQuota(added.fingerprint, join(isolated, 'auth.json'));
      await probeAll({ autoCaptureCodex: false });
      return {
        state: 'succeeded',
        fingerprint: added.fingerprint,
        message: '已成功登录并保存新的 Codex 账号，并已同步该账号的实时额度。'
      };
    } finally {
      rmSync(isolated, { recursive: true, force: true });
    }
  }


  function switchPreflight(route, api) {
    if (route.storeMode !== 'file') return '当前 Codex 登录存储方式不支持直接切换。';
    if (route.environmentKey || environment.OPENAI_BASE_URL) {
      return '检测到会覆盖 Codex 文件配置的环境变量，请清除覆盖后重试。';
    }
    if (route.hasProfileOverride || (api && route.config.get('model_providers') !== undefined)
      || (!api && !route.safeSubscriptionDefault)) {
      return '当前 Codex 配置使用了会覆盖默认供应商的设定，请在 Codex 调整后重试。';
    }
    if (route.forcedLogin && route.forcedLogin !== (api ? 'api' : 'chatgpt')) {
      return 'Codex 当前认证策略不允许该登录方式。';
    }
    return null;
  }

  function switchTarget(req, route) {
    if (req.action === 'switchCodexAPI') {
      const profile = route.profiles.find(entry => entry.id === req.targetFingerprint);
      return profile ? { profile } : null;
    }
    if (req.action === 'restoreCodexSubscription') {
      const previous = priorSubscription();
      return previous ? { subscription: previous } : null;
    }
    const fingerprint = req.targetFingerprint;
    if (typeof fingerprint !== 'string' || !fingerprintPattern.test(fingerprint)) return null;
    const snapshot = readCodexAuthFile(join(codexDir, fingerprint + '.json'));
    if (snapshot?.fingerprint !== fingerprint) return null;
    return { subscription: { ...snapshot, model: priorSubscription()?.model } };
  }

  // One authorized switch for an interrupted, pinned local CLI turn. No
  // window restarts, forced interrupts, API proxies or inferred balances.
  function canHandoff(req, route) {
    const t = now();
    if (req.forceInterrupt || req.policy !== 'cliOnlyNoAppRestart' || !route.subscription ||
        req.expectedSource !== route.oauthFingerprint || req.expectedSource === req.targetFingerprint ||
        !Number.isFinite(req.limitAt) || req.limitAt > t || t - req.limitAt > 300 ||
        t - req.createdAt > 35 || !validRequest(req, t)) return false;
    const latest = readJSON(requestPath);
    if (!allowsAccountWork(stateDir, req) || latest?.version !== 1 || latest.allowCodexQuickSwitch !== true ||
        !latest.requests?.some(r => r.id === req.id && r.action === req.action &&
          r.targetFingerprint === req.targetFingerprint && r.expectedSource === req.expectedSource &&
          r.limitAt === req.limitAt && validRequest(r, t))) return false;
    const fresh = w => {
      const at = Date.parse(w?.observedAt) / 1000;
      return Number.isFinite(w?.remainingPercent) && w.remainingPercent >= 0 && w.remainingPercent <= 100 &&
        at >= req.limitAt && at <= t + 1 && t - at <= 120 && Date.parse(w.resetsAt) / 1000 > t;
    };
    const current = latestProbe.codexAccountQuotas[req.expectedSource];
    const target = latestProbe.codexAccountQuotas[req.targetFingerprint];
    return [current?.fiveHour, current?.weekly].some(w => fresh(w) && w.remainingPercent === 0) &&
      [target?.fiveHour, target?.weekly].every(w => fresh(w) && w.remainingPercent > 0);
  }

  async function handleSwitchCodex(req) {
    const pinned = req.action === 'persistentSwitchCodex';
    const cancelled = { state: 'failed', message: '接力条件已变化，已停止自动切换。' };
    const api = req.action === 'switchCodexAPI';
    const policy = validPolicies.has(req.policy) ? req.policy : 'confirmAndRestartApp';
    const preliminary = inspectCodex();
    if (pinned && !canHandoff(req, preliminary)) return cancelled;
    const rejection = switchPreflight(preliminary, api);
    if (rejection) return { state: 'failed', message: rejection };
    if (!switchTarget(req, preliminary)) {
      return { state: 'failed', message: api ? '该 API 账号已不可用。' : '找不到可恢复的 Codex 登录，请重新登录添加。' };
    }

    const procs = await detectProcesses();
    const hasActiveTasks = procs.codexActiveCLI > 0;
    if (pinned && procs.codexActiveCLI !== 0) return cancelled;
    if (policy === 'blockWhenBusy' && hasActiveTasks) {
      return {
        state: 'blocked_busy',
        message: '当前有 ' + procs.codexActiveCLI + ' 个 Codex 任务正在运行，按你的设置已先拦住切换。'
      };
    }
    if (policy === 'confirmAndRestartApp' && hasActiveTasks && req.forceInterrupt !== true) {
      return {
        state: 'needs_confirmation',
        message: '当前有 ' + procs.codexActiveCLI + ' 个 Codex 任务正在运行，确认后将退出并自动重启 Codex 完成切换。'
      };
    }

    mkdirSync(codexHome, { recursive: true, mode: 0o700 });
    if (!acquireDirLock(lockPath)) return { state: 'failed', message: '正在执行另一次切换，请稍后再试。' };

    const shouldRestart = policy !== 'cliOnlyNoAppRestart';
    let didQuit = false;
    let committed = false;
    let target;
    try {
      if (shouldRestart && procs.codexDesktopRunning) {
        didQuit = await quitApp('ChatGPT');
        if (!didQuit) return { state: 'failed', message: 'Codex 桌面仍在运行。请退出后再试。' };
      }

      const route = inspectCodex();
      const issue = switchPreflight(route, api);
      if (issue) return { state: 'failed', message: issue };
      if (pinned && !canHandoff(req, route)) return cancelled;
      target = switchTarget(req, route);
      if (!target) return { state: 'failed', message: '目标登录已经改变，请重新选择。' };
      if (route.subscription) {
        rememberSubscription(route);
      }
      const previous = [route.configRaw, route.authRaw];
      const next = target.profile ? [
        renderRouteConfig(route.config, target.profile, target.profile.model || route.currentModel),
        Buffer.from(JSON.stringify({ auth_mode: 'apikey', OPENAI_API_KEY: target.profile.key }) + '\n')
      ] : [
        route.subscription ? route.configRaw : renderRouteConfig(route.config, null, target.subscription.model),
        Buffer.from(target.subscription.raw)
      ];
      const previousVersions = startCodexSwitchBackup(backupDirectory, pendingPath, previous, next);
      if (codexPaths.some((path, index) => versionOf(readRegularFile(path)) !== previousVersions[index])) {
        clearCodexSwitchJournal(pendingPath, backupDirectory);
        return { state: 'failed', message: 'Codex 文件已被其他程序修改，请刷新后重试。' };
      }

      try {
        applyCodexPair(codexPaths, next, commitSwitchFile);
        const matchesTarget = current => target.profile ? current.activeAPI?.id === target.profile.id
          : current.subscription && current.oauthFingerprint === target.subscription.fingerprint;
        if (!matchesTarget(inspectCodex({ duringSwitch: true }))) throw new Error('unexpected Codex route');
        const codexBin = findBinary('codex');
        if (codexBin) {
          const status = await runCommand(codexBin, ['login', 'status'], {
            timeoutMs: 8000, cwd: codexHome, env: isolatedCodexEnv(codexHome)
          });
          if (status.code !== 0) throw new Error('Codex login rejected');
        }
        if (!matchesTarget(inspectCodex({ duringSwitch: true }))) throw new Error('changed Codex route');
        const retainLegacyPair = !route.subscription && route.activeAPI?.source !== 'openAI'
          && route.activeAPI?.source !== 'custom' && route.activeAPI?.source !== 'ccSwitch'
          && previous.some(bytes => bytes !== null);
        clearCodexSwitchJournal(pendingPath, backupDirectory, retainLegacyPair);
        committed = true;
      } catch {
        try {
          if (!recoverCodexSwitch(codexPaths, backupDirectory, pendingPath)) throw new Error('no switch journal');
        } catch {
          latestProbe.lastDriftWarning = 'Codex 文件在切换时发生变化，私有备份已保留。请检查后再继续切换。';
          return { state: 'failed', message: latestProbe.lastDriftWarning };
        }
        return { state: 'failed', message: 'Codex 切换未通过检查，已恢复原有登录与配置。' };
      }
    } finally {
      releaseDirLock(lockPath);
      if (didQuit && !committed) {
        try { await launchApp('ChatGPT'); } catch {}
      }
    }

    let opened = false;
    if (shouldRestart) {
      try { opened = await launchApp('ChatGPT') !== false; } catch {}
    }
    latestProbe.lastDriftWarning = null;
    await probeAll({ autoCaptureCodex: false, refreshCodexInProbe: false });
    const fingerprint = target.subscription?.fingerprint ?? null;
    if (fingerprint) {
      await refreshSingleCodexAccountQuota(fingerprint, codexPaths[1]);
      publish();
    }

    if (verifyTimer) clearTimeout(verifyTimer);
    if (postSwitchVerifyDelayMs > 0) {
      verifyTimer = setTimeout(() => {
        try {
          const route = inspectCodex();
          if (target.profile ? route.activeAPI?.id === target.profile.id : route.oauthFingerprint === fingerprint && route.subscription) return;
          latestProbe.lastDriftWarning = 'Codex 登录或供应商发生变化，请刷新后核对当前账号。';
          publish();
        } catch {
          // Let the next probe report unavailable configuration.
        }
      }, postSwitchVerifyDelayMs);
      verifyTimer.unref?.();
    }

    return {
      state: 'succeeded',
      fingerprint,
      message: shouldRestart && opened ? '已切换 Codex 登录并重新打开桌面应用。' : '已切换新版 Codex 会话使用的登录，请重新打开已有桌面窗口使其生效。'
    };
  }

  function saveAPIProfiles(entries) {
    const profiles = readAPIProfiles(apiDir);
    for (const entry of entries) {
      const imported = entry.ccSwitchID && profiles.find(p => p.ccSwitchID === entry.ccSwitchID);
      const sameCredential = profiles.find(p => p.baseURL === entry.baseURL && p.key === entry.key);
      const prior = imported || sameCredential;
      if (imported && sameCredential && imported.id !== sameCredential.id) return false;
      if (prior && (prior.baseURL !== entry.baseURL || prior.key !== entry.key || prior.model !== entry.model)
        && inspectCodex().providerID === prior.providerID) return false;
      const id = prior?.id ?? randomUUID();
      const index = profiles.findIndex(p => p.id === id);
      const profile = { ccSwitchID: prior?.ccSwitchID, ...entry, id, providerID: managedProviderID(id) };
      if (index >= 0) profiles[index] = profile;
      else profiles.push(profile);
    }
    atomicJSON(join(apiDir, 'credentials.json'), profiles);
    syncDirectory(apiDir);
    latestProbe.codexAPIAccounts = profiles.map(publicAPIAccount);
    return true;
  }

  async function handleAddCodexAPI(req) {
    const baseURL = req.apiBaseURL === undefined || req.apiBaseURL === null
      ? officialAPIBase
      : apiEndpoint(req.apiBaseURL, true);
    const model = modelName(req.apiModel);
    if (!baseURL || (req.apiModel && !model)) return { state: 'failed', message: '请核对 API 地址或模型名称。' };
    const host = endpointHost(baseURL, []);
    if (!host) return { state: 'failed', message: 'API 地址无效。' };
    const key = apiKey(await requestAPIKey(host));
    if (!key) return { state: 'failed', message: '未保存密钥。请在账号助手的输入框内输入有效密钥。' };
    if (containsSecret(decodeURIComponent(baseURL), [key])) return { state: 'failed', message: '请从 API 地址中移除密钥。' };
    const official = baseURL === officialAPIBase;
    const saved = saveAPIProfiles([{
      name: safeLabel(req.apiName, [key], official ? 'OpenAI API' : 'Codex API'),
      source: official ? 'openAI' : 'custom',
      baseURL,
      key,
      model: model && !containsSecret(model, [key]) ? model : null
    }]);
    if (!saved) return { state: 'failed', message: '请先切换到其他入口，再更新当前 API 账号。' };
    return { state: 'succeeded', message: '已保存 API 账号。选择该账号可切换 Codex 登录。' };
  }

  async function handleCCSwitch(req) {
    const listing = req.action === 'listCCSwitchCodex';
    if (listing) {
      latestProbe.ccSwitchCodexCandidates = [];
      ccSwitchSelection.clear();
    }
    let candidates;
    try { candidates = await readCCSwitchProfiles(ccSwitchDir, salt, runCommand); } catch {
      return { state: 'failed', message: '无法读取 CC Switch 本地数据库。' };
    }
    if (!candidates) return { state: 'failed', message: '未找到 CC Switch 本地数据库。' };
    const revision = ({ name, baseURL, key, model }) => createHmac('sha256', salt)
      .update(JSON.stringify([name, baseURL, key, model])).digest('hex');
    if (listing) {
      ccSwitchSelection = new Map(candidates.filter(c => !c.kind).map(c => [c.id, revision(c)]));
      latestProbe.ccSwitchCodexCandidates = candidates.map(({ id, name, endpointHost, isCurrent, kind }) =>
        ({ id, name, endpointHost, isCurrent, ...(kind ? { kind } : {}) }));
      return { state: 'succeeded', message: candidates.length ? '请选择要导入的供应商。' : '未找到可导入的 Codex API 或 OpenAI 登录。' };
    }
    if (!Array.isArray(req.ccSwitchCandidateIDs) || req.ccSwitchCandidateIDs.length === 0) {
      return { state: 'failed', message: '请先勾选要导入的 CC Switch 供应商。' };
    }
    const ids = new Set(req.ccSwitchCandidateIDs);
    const selected = candidates.filter(candidate => !candidate.kind && ids.has(candidate.id) && ccSwitchSelection.get(candidate.id) === revision(candidate));
    if (selected.length !== ids.size) return { state: 'failed', message: 'CC Switch 供应商已变更，请重新勾选后再导入。' };
    const saved = saveAPIProfiles(selected.map(({ id, name, baseURL, key, model }) => ({
      ccSwitchID: id, name, source: 'ccSwitch', baseURL, key, model
    })));
    if (!saved) return { state: 'failed', message: '选中的入口与正在使用或已保存的 API 账号冲突。' };
    return { state: 'succeeded', message: '已导入所选 API 账号。选择账号可切换 Codex 登录。' };
  }

  function handleDeleteCodexAPI(req) {
    const route = inspectCodex();
    const profile = route.profiles.find(entry => entry.id === req.targetFingerprint);
    if (!profile) return { state: 'failed', message: '未找到该 API 账号。' };
    if (route.providerID === profile.providerID) {
      return { state: 'failed', message: '该 API 账号正在使用，请先切换到其他账号。' };
    }
    const remaining = route.profiles.filter(entry => entry.id !== profile.id);
    atomicJSON(join(apiDir, 'credentials.json'), remaining);
    syncDirectory(apiDir);
    latestProbe.codexAPIAccounts = remaining.map(publicAPIAccount);
    return { state: 'succeeded', message: '已移除该 API 账号。' };
  }

  async function handleAntigravityLoginFlow(req, { isAdd = false } = {}) {
    const forceInterrupt = Boolean(req.forceInterrupt);
    const agyBin = findBinary('agy');
    if (!agyBin) {
      return { state: 'failed', message: '未找到 Antigravity 组件，请先确认已安装 Antigravity。' };
    }

    const procs = await detectProcesses();
    if (procs.antigravityActiveCLI > 0 && !forceInterrupt) {
      return {
        state: 'needs_confirmation',
        message: `检测到 ${procs.antigravityActiveCLI} 个运行中的 Antigravity 任务，确认后将退出应用并打开浏览器选择 Google 账号。`
      };
    }

    const shouldRestartDesktop = procs.antigravityDesktopRunning;
    if (shouldRestartDesktop) {
      await quitApp('Antigravity');
    }

    const logoutRes = await runCommand(agyBin, ['logout'], { timeoutMs: 15_000 });
    if (logoutRes.code !== 0) {
      if (shouldRestartDesktop) await launchApp('Antigravity');
      return { state: 'failed', message: '未能切换当前 Antigravity 登录状态，请重试。' };
    }

    const loginRes = await runCommand(agyBin, ['login'], { timeoutMs: 180_000 });
    if (loginRes.code !== 0) {
      if (shouldRestartDesktop) await launchApp('Antigravity');
      return { state: 'failed', message: 'Google 登录未完成或已取消。' };
    }

    // Refresh quota plugin file once if installed.
    const quotaScript = join(home, '.gemini', 'config', 'plugins', storageName + '-quota', 'scripts', 'refresh-account-quota.mjs');
    if (existsSync(quotaScript)) {
      await runCommand(process.execPath, [quotaScript, '--once'], { timeoutMs: 12_000 });
    }

    const probed = await probeAll({ autoCaptureCodex: false });
    if (probed.antigravityActiveFingerprint) {
      await refreshActiveAntigravityQuota(probed.antigravityActiveFingerprint);
      publish();
    }

    if (shouldRestartDesktop || !isAdd) {
      await launchApp('Antigravity');
    }

    return {
      state: 'succeeded',
      fingerprint: probed.antigravityActiveFingerprint,
      message: isAdd
        ? '已登录并记住新的 Antigravity 账号，实时额度已刷新。'
        : '已切换并重新打开 Antigravity，现在已是新账号。'
    };
  }

  async function handleDeleteCodexSnapshot(req) {
    const targetFp = typeof req.targetFingerprint === 'string' ? req.targetFingerprint.trim() : '';
    if (!fingerprintPattern.test(targetFp)) {
      return { state: 'failed', message: '目标账号无效。' };
    }
    const targetPath = join(codexDir, `${targetFp}.json`);
    if (existsSync(targetPath)) {
      unlinkSync(targetPath);
    }
    if (latestProbe.codexAccountQuotas?.[targetFp]) {
      const next = { ...latestProbe.codexAccountQuotas };
      delete next[targetFp];
      latestProbe.codexAccountQuotas = next;
    }
    await probeAll({ autoCaptureCodex: false });
    return { state: 'succeeded', message: '已删除该账号的本地登录记录。' };
  }

  async function drain() {
    if (!allowsAccountWork(stateDir)) return;
    if (processing) {
      publish();
      return;
    }
    processing = true;
    try {
      const envelope = readJSON(requestPath);
      const payload = envelope?.version === 1 ? envelope : null;
      const allowAutoCapture = payload?.allowCodexQuickSwitch !== false;
      const requests = Array.isArray(payload?.requests) ? payload.requests : [];
      let handledAny = false;

      for (const req of requests) {
        if (!validRequest(req, now()) || !allowsAccountWork(stateDir, req)) continue;
        const id = req.id.toLowerCase();
        if (receipts.has(id)) continue;

        handledAny = true;
        receipts.set(id, { state: 'running', action: req.action, updatedAt: now() });
        publish();

        let result;
        try {
          if (req.action === 'probe') {
            await probeAll({ autoCaptureCodex: allowAutoCapture });
            result = { state: 'succeeded', message: '已刷新当前账号状态。' };
          } else if (req.action === 'refreshQuotas') {
            await probeAll({ autoCaptureCodex: allowAutoCapture, refreshQuotas: true });
            result = { state: 'succeeded', message: '已实时刷新全部账号额度。' };
          } else if (req.action === 'captureCodex') {
            result = await handleCaptureCodex();
          } else if (req.action === 'loginAddCodex') {
            result = await handleLoginAddCodex();
          } else if (apiActions.has(req.action)) {
            if (payload.allowCodexQuickSwitch !== true) {
              result = { state: 'failed', message: '请先启用 Codex 一键切换。' };
            } else if (req.action === 'addCodexAPI') {
              result = await handleAddCodexAPI(req);
            } else if (req.action === 'listCCSwitchCodex' || req.action === 'importCCSwitchCodex') {
              result = await handleCCSwitch(req);
            } else if (req.action === 'deleteCodexAPI') {
              result = handleDeleteCodexAPI(req);
            } else {
              result = await handleSwitchCodex(req);
            }
            let route = null;
            try { route = inspectCodex(); } catch {}
            refreshCodexStatus(route);
          } else if (req.action === 'switchCodex' || req.action === 'persistentSwitchCodex') {
            if (payload?.allowCodexQuickSwitch === false || (req.action === 'persistentSwitchCodex' && payload?.allowCodexQuickSwitch !== true)) {
              result = { state: 'failed', message: '你已关闭 Codex 一键切换，可在右上角「切换设置」中打开。' };
            } else {
              result = await handleSwitchCodex(req);
            }
          } else if (req.action === 'loginAddAntigravity') {
            result = await handleAntigravityLoginFlow(req, { isAdd: true });
          } else if (req.action === 'switchAntigravityGuided') {
            if (payload?.allowAntigravityGuidedSwitch === false) {
              result = { state: 'failed', message: '你已关闭 Antigravity 一键切换，可在右上角「切换设置」中打开。' };
            } else {
              result = await handleAntigravityLoginFlow(req, { isAdd: false });
            }
          } else if (req.action === 'deleteCodexSnapshot') {
            result = await handleDeleteCodexSnapshot(req);
          } else if (req.action === 'shutdown') {
            receipts.set(id, { state: 'succeeded', action: 'shutdown', message: '已停止后台切号服务。', updatedAt: now() });
            publish();
            setTimeout(() => process.exit(0), 100);
            return;
          } else {
            result = { state: 'failed', message: '未知操作。' };
          }
        } catch {
          result = { state: 'failed', message: '账号助手未能完成该操作。' };
        }

        if (req.includeDisplay === true && result.state === 'succeeded' && allowsAccountWork(stateDir, req)) {
          try { writeDisplayReply(id); } catch { /* Display is optional. Preserve the operation's real result. */ }
        }
        receipts.set(id, {
          state: result.state,
          action: req.action,
          fingerprint: result.fingerprint ?? null,
          message: result.message ?? null,
          updatedAt: now()
        });
        publish();
      }

      if (!handledAny && allowsAccountWork(stateDir)) {
        await probeAll({ autoCaptureCodex: allowAutoCapture });
      }
    } finally {
      processing = false;
    }
  }

  return {
    publish,
    probeAll,
    refreshAllCodexQuotas,
    drain,
    getStatus: () => readJSON(statusPath)
  };
}

function startDaemon(stateDir) {
  mkdirSync(stateDir, { recursive: true, mode: 0o700 });
  const daemonLockPath = join(stateDir, '.account-helper-daemon.lock');
  if (!acquireDirLock(daemonLockPath)) return;
  process.once('exit', () => releaseDirLock(daemonLockPath));
  let helper;
  const check = () => {
    try {
      const snap = exportFillStatusToHome({ stateDir });
      drainReminderSyncRequests({ stateDir, snapshot: snap }).catch(() => {});
    } catch {}
    if (!allowsAccountWork(stateDir)) return;
    helper ??= createAccountHelper(stateDir);
    helper.drain().catch(() => {});
  };
  let pending = false;
  const trigger = () => {
    if (pending) return;
    pending = true;
    setTimeout(() => {
      pending = false;
      check();
    }, 150);
  };

  check();
  const timer = setInterval(check, heartbeatIntervalMs);

  let watcher = null;
  try {
    watcher = watch(stateDir, (_, filename) => {
      if (!filename || filename === requestFileName || filename === modulePolicyName || filename === 'status.json' || filename === 'reminder-sync-requests.json') trigger();
    });
    watcher.on('error', () => {});
  } catch {
    // Fallback to periodic polling.
  }

  const shutdown = () => {
    clearInterval(timer);
    watcher?.close();
    process.exit(0);
  };
  process.on('SIGTERM', shutdown);
  process.on('SIGINT', shutdown);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv.includes('--refresh-antigravity-once')) {
    const agyBin = locateBinary('agy', homedir());
    if (!agyBin) {
      process.stderr.write('agy binary not found\n');
      process.exit(1);
    }
    const bridgeDir = process.env.FILL_ANTIGRAVITY_QUOTA_DIR || join(homedir(), '.fill', 'agent-bridge');
    const containerDirs = [
      join(homedir(), 'Library', 'Containers', 'com.eliomoss.tokenfield', 'Data', 'Library', 'Application Support', 'Tokenfield'),
      join(homedir(), 'Library', 'Containers', 'app.fill.quota', 'Data', 'Library', 'Application Support', 'Fill')
    ].filter(d => existsSync(d));
    const res = await defaultRunCommand(agyBin, ['usage', '--json'], { timeoutMs: 10_000 });
    if (res.code !== 0) {
      writeDirectAntigravityQuota(bridgeDir, null, 'commandFailed');
      for (const dir of containerDirs) { try { writeDirectAntigravityQuota(dir, null, 'commandFailed'); } catch {} }
      process.exit(1);
    }
    const parsed = JSON.parse(res.stdout);
    const snap = writeDirectAntigravityQuota(bridgeDir, parsed);
    if (!snap) process.exit(1);
    for (const dir of containerDirs) { try { writeDirectAntigravityQuota(dir, parsed); } catch {} }
    try { exportFillStatusToHome({ bridgeDir }); } catch {}
    process.stdout.write(JSON.stringify(snap) + '\n');
    process.exit(0);
  }
  if (process.argv.includes('--export-status-once') || process.argv.includes('--status-text')) {
    const bridgeDir = process.env.FILL_ANTIGRAVITY_QUOTA_DIR || join(homedir(), '.fill', 'agent-bridge');
    const snap = exportFillStatusToHome({ bridgeDir });
    if (process.argv.includes('--status-text')) {
      process.stdout.write(formatStatusText(snap) + '\n');
    } else {
      process.stdout.write(JSON.stringify(snap, null, 2) + '\n');
    }
    process.exit(0);
  }
  const stateDir = process.argv[2];
  if (!stateDir) {
    process.stderr.write('Usage: fill-account-helper.mjs <state-directory>\n');
    process.exit(2);
  }
  startDaemon(stateDir);
}
