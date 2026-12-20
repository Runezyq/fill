#!/usr/bin/env node
import {
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  renameSync,
  statSync,
  unlinkSync,
  writeFileSync
} from 'node:fs';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';

const PLUGIN_VERSION = '1.3.0';
const FIVE_HOURS_MS = 5 * 60 * 60 * 1000;
const SEVEN_DAYS_MS = 7 * 24 * 60 * 60 * 1000;
const STALE_RESET_GRACE_MS = 12 * 60 * 60 * 1000;
const STALE_OBSERVED_MAX_MS = 48 * 60 * 60 * 1000;
const SCAN_CACHE_VERSION = 2;

function formatLocalDay(ms) {
  const d = new Date(ms);
  const year = d.getFullYear();
  const month = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

function emptyBucket() {
  return {
    inputTokens: 0,
    outputTokens: 0,
    cacheReadTokens: 0,
    totalTokens: 0,
    requests: 0
  };
}

function addEntryToBucket(bucket, entry) {
  bucket.inputTokens += entry.inputTokens;
  bucket.outputTokens += entry.outputTokens;
  bucket.cacheReadTokens += entry.cacheReadTokens;
  // Match Codex/OpenAI total_tokens semantics where cached input tokens are part of total input volume.
  bucket.totalTokens += entry.inputTokens + entry.cacheReadTokens + entry.outputTokens;
  bucket.requests += 1;
}

function readStdinJson() {
  if (process.stdin.isTTY) return {};
  try {
    const raw = readFileSync(0, 'utf8').trim();
    if (!raw) return {};
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' ? parsed : {};
  } catch {
    return {};
  }
}

function atomicWriteJson(filePath, payload) {
  const dir = dirname(filePath);
  mkdirSync(dir, { recursive: true });
  const tmpPath = join(dir, `.${Date.now()}-${process.pid}.tmp`);
  try {
    writeFileSync(tmpPath, `${JSON.stringify(payload, null, 2)}\n`, { flag: 'wx', mode: 0o600 });
    renameSync(tmpPath, filePath);
  } catch (err) {
    try { unlinkSync(tmpPath); } catch {}
    throw err;
  }
}

function resolveAppDataDir(stdinPayload) {
  if (process.env.TOKENFIELD_AGY_APP_DATA_DIR) {
    return resolve(process.env.TOKENFIELD_AGY_APP_DATA_DIR);
  }
  const transcriptPath = typeof stdinPayload.transcriptPath === 'string' ? stdinPayload.transcriptPath : '';
  if (transcriptPath) {
    const marker = '/brain/';
    const idx = transcriptPath.indexOf(marker);
    if (idx > 0) return transcriptPath.slice(0, idx);
  }
  const pluginData = process.env.PLUGIN_DATA || '';
  if (pluginData) {
    const marker = '/plugin_data/';
    const idx = pluginData.indexOf(marker);
    if (idx > 0) return pluginData.slice(0, idx);
  }
  return join(homedir(), '.gemini', 'antigravity');
}

function resolvePluginDataDir(appDataDir) {
  if (process.env.PLUGIN_DATA && process.env.PLUGIN_DATA.trim()) {
    return resolve(process.env.PLUGIN_DATA.trim());
  }
  return join(appDataDir, 'plugin_data', 'tokenfield-quota');
}

function parseTranscriptFile(filePath) {
  const entries = [];
  let latestModel = '';
  let lastActivityMs = 0;

  let raw = '';
  try {
    raw = readFileSync(filePath, 'utf8');
  } catch {
    return { entries, latestModel, lastActivityMs };
  }

  for (const line of raw.split('\n')) {
    if (!line || !line.includes('PLANNER_RESPONSE')) continue;
    let obj;
    try {
      obj = JSON.parse(line);
    } catch {
      continue;
    }
    if (!obj || obj.type !== 'PLANNER_RESPONSE') continue;

    const inputTokens = Number(obj.input_tokens) || 0;
    const outputTokens = Number(obj.output_tokens) || 0;
    const cacheReadTokens = Number(obj.cache_read_tokens) || 0;
    const model = typeof obj.model === 'string' ? obj.model.trim() : '';
    const ts = typeof obj.created_at === 'string' ? Date.parse(obj.created_at) : NaN;

    if (model) latestModel = model;
    if (Number.isFinite(ts) && ts > lastActivityMs) lastActivityMs = ts;

    if (inputTokens > 0 || outputTokens > 0 || cacheReadTokens > 0) {
      entries.push({
        ts: Number.isFinite(ts) ? ts : 0,
        model,
        inputTokens,
        outputTokens,
        cacheReadTokens
      });
    }
  }

  return { entries, latestModel, lastActivityMs };
}

function loadScanCache(cachePath) {
  try {
    const parsed = JSON.parse(readFileSync(cachePath, 'utf8'));
    if (parsed && parsed.version === SCAN_CACHE_VERSION && parsed.files && typeof parsed.files === 'object') {
      return parsed.files;
    }
  } catch {}
  return {};
}

function scanTranscripts(appDataDir, cachePath, activeConversationId, nowMs) {
  const brainDir = join(appDataDir, 'brain');
  const prevCache = loadScanCache(cachePath);
  const nextCache = {};
  const candidates = [];

  if (existsSync(brainDir)) {
    let dirs = [];
    try {
      dirs = readdirSync(brainDir, { withFileTypes: true });
    } catch {
      dirs = [];
    }
    for (const dirent of dirs) {
      if (!dirent.isDirectory()) continue;
      const convId = dirent.name;
      const logPath = join(brainDir, convId, '.system_generated', 'logs', 'transcript.jsonl');
      let st;
      try {
        st = statSync(logPath);
      } catch {
        continue;
      }
      if (!st.isFile()) continue;
      candidates.push({ convId, logPath, mtimeMs: st.mtimeMs, size: st.size });
    }
  }

  candidates.sort((a, b) => b.mtimeMs - a.mtimeMs);
  const selected = candidates;
  if (activeConversationId) {
    const idx = selected.findIndex(c => c.convId === activeConversationId);
    if (idx > 0) {
      const [match] = selected.splice(idx, 1);
      selected.unshift(match);
    }
  }

  const startOfToday = new Date(nowMs);
  startOfToday.setHours(0, 0, 0, 0);
  const todayStartMs = startOfToday.getTime();
  const fiveHoursAgoMs = nowMs - FIVE_HOURS_MS;
  const sevenDaysAgoMs = nowMs - SEVEN_DAYS_MS;

  const window5hUsage = emptyBucket();
  const todayUsage = emptyBucket();
  const window7dUsage = emptyBucket();
  const dailyMap = new Map();

  let currentSession = null;
  let globalLatestModel = '';
  let globalLatestMs = 0;

  for (const item of selected) {
    const cached = prevCache[item.convId];
    let parsed;
    if (cached && cached.mtimeMs === item.mtimeMs && cached.size === item.size && Array.isArray(cached.entries)) {
      parsed = cached;
    } else {
      const fresh = parseTranscriptFile(item.logPath);
      parsed = {
        mtimeMs: item.mtimeMs,
        size: item.size,
        latestModel: fresh.latestModel,
        lastActivityMs: fresh.lastActivityMs,
        entries: fresh.entries
      };
    }
    nextCache[item.convId] = parsed;

    if (parsed.lastActivityMs > globalLatestMs && parsed.latestModel) {
      globalLatestMs = parsed.lastActivityMs;
      globalLatestModel = parsed.latestModel;
    }

    for (const entry of parsed.entries) {
      if (entry.ts >= fiveHoursAgoMs) addEntryToBucket(window5hUsage, entry);
      if (entry.ts >= todayStartMs) addEntryToBucket(todayUsage, entry);
      if (entry.ts >= sevenDaysAgoMs) addEntryToBucket(window7dUsage, entry);

      const stampMs = entry.ts > 0 ? entry.ts : (parsed.lastActivityMs || item.mtimeMs);
      if (Number.isFinite(stampMs) && stampMs > 0) {
        const dayKey = formatLocalDay(stampMs);
        let dayBucket = dailyMap.get(dayKey);
        if (!dayBucket) {
          dayBucket = {
            date: dayKey,
            model: null,
            ...emptyBucket(),
            lastActivityMs: 0
          };
          dailyMap.set(dayKey, dayBucket);
        }
        addEntryToBucket(dayBucket, entry);
        if (stampMs >= dayBucket.lastActivityMs) {
          dayBucket.lastActivityMs = stampMs;
          if (entry.model) dayBucket.model = entry.model;
          else if (!dayBucket.model && parsed.latestModel) dayBucket.model = parsed.latestModel;
        }
      }
    }

    const isTargetSession = activeConversationId
      ? item.convId === activeConversationId
      : currentSession === null;
    if (isTargetSession && parsed.entries.length > 0) {
      const sessBucket = emptyBucket();
      for (const entry of parsed.entries) addEntryToBucket(sessBucket, entry);
      currentSession = {
        conversationId: item.convId,
        model: parsed.latestModel || null,
        ...sessBucket,
        lastActivityAt: parsed.lastActivityMs > 0 ? new Date(parsed.lastActivityMs).toISOString() : null
      };
    }
  }

  try {
    atomicWriteJson(cachePath, { version: SCAN_CACHE_VERSION, files: nextCache });
  } catch {}

  const dailyUsage = Array.from(dailyMap.values())
    .sort((a, b) => a.date.localeCompare(b.date))
    .map(item => ({
      date: item.date,
      model: item.model || null,
      inputTokens: item.inputTokens,
      outputTokens: item.outputTokens,
      cacheReadTokens: item.cacheReadTokens,
      totalTokens: item.totalTokens,
      requests: item.requests,
      lastActivityAt: item.lastActivityMs > 0 ? new Date(item.lastActivityMs).toISOString() : null
    }));

  return {
    window5hUsage,
    todayUsage,
    window7dUsage,
    dailyUsage,
    currentSession,
    latestModel: currentSession?.model || globalLatestModel || null
  };
}

function inferPoolKey(modelName) {
  const raw = String(modelName || '');
  const third = /claude|gpt|^3p$/i.test(raw);
  const google = /gemini/i.test(raw);
  if (third === google) return null;
  return third ? '3p' : 'gemini';
}

function readOptionalQuotaSamples(appDataDir, preferredPool, nowMs) {
  const samplesPath = join(appDataDir, 'plugin_data', 'agy-powertools', 'quota-samples.json');
  if (!existsSync(samplesPath)) return null;

  let list;
  try {
    list = JSON.parse(readFileSync(samplesPath, 'utf8'));
  } catch {
    return null;
  }
  if (!Array.isArray(list) || list.length === 0) return null;

  const parseEntry = item => {
    if (!item || item.active === false || typeof item.id !== 'string' || !Array.isArray(item.checkpoints) || item.checkpoints.length === 0) {
      return null;
    }
    const separator = item.id.lastIndexOf('::');
    const scope = separator === -1 ? '' : item.id.slice(0, separator);
    const suffix = separator === -1 ? item.id : item.id.slice(separator + 2);
    const lower = suffix.toLowerCase();
    const isWeekly = lower.includes('weekly') || lower.includes('7d');
    const isFiveHour = lower.includes('5h') || lower.includes('five');
    const pool = inferPoolKey(lower.replace(/^3p[-_].*/, '3p'));
    if (!pool || pool !== preferredPool || isWeekly === isFiveHour) return null;

    const last = item.checkpoints[item.checkpoints.length - 1];
    const fraction = last?.fraction;
    const atMs = last?.atMs ?? item.lastAt;
    const resetTimeMs = item.resetTimeMs;
    if (resetTimeMs != null && (!Number.isFinite(resetTimeMs) || resetTimeMs < 0 ||
        resetTimeMs - atMs > (isFiveHour ? FIVE_HOURS_MS + 3600000 : SEVEN_DAYS_MS + 86400000))) return null;
    if (!Number.isFinite(fraction) || fraction < 0 || fraction > 1 || !Number.isFinite(atMs) || atMs <= 0 || atMs > nowMs) return null;

    const clampedRemaining = Number((fraction * 100).toPrecision(15));
    const clampedUsed = Math.max(0, Math.min(100, Math.round((100 - clampedRemaining) * 100) / 100));
    const isTooOldReset = Number.isFinite(resetTimeMs) && resetTimeMs > 0 && (nowMs - resetTimeMs) > STALE_RESET_GRACE_MS;
    const isTooOldSample = (nowMs - atMs) > STALE_OBSERVED_MAX_MS;
    if (isTooOldReset || isTooOldSample) return null;

    return {
      pool,
      kind: isFiveHour ? 'fiveHour' : 'weekly',
      scope,
      atMs,
      window: {
        remainingPercent: clampedRemaining,
        usedPercent: clampedUsed,
        resetsAt: Number.isFinite(resetTimeMs) && resetTimeMs > 0 ? new Date(resetTimeMs).toISOString() : null,
        observedAt: new Date(atMs).toISOString(),
        tokens: Number.isFinite(Number(last?.observedTokens)) ? Math.round(Number(last.observedTokens)) : null,
        requests: Number.isFinite(Number(last?.observedRequests)) ? Math.round(Number(last.observedRequests)) : null,
        estimatedCostUSD: Number.isFinite(Number(last?.observedCost))
          ? Math.round(Number(last.observedCost) * 100) / 100
          : null
      }
    };
  };

  const parsed = list.map(parseEntry).filter(Boolean);
  // Never leak the profile prefix into the bridge. Without a unique active
  // profile even two otherwise valid windows can belong to different people.
  if (new Set(parsed.map(sample => sample.scope)).size !== 1) return null;

  const pickBest = kind => {
    const candidates = parsed.filter(p => p.kind === kind).sort((a, b) => b.atMs - a.atMs);
    const latest = candidates[0];
    if (!latest) return null;
    if (candidates.some(p => p.atMs === latest.atMs && (
      p.window.remainingPercent !== latest.window.remainingPercent ||
      p.window.resetsAt !== latest.window.resetsAt
    ))) return null;
    return latest;
  };

  const bestFive = pickBest('fiveHour');
  const bestWeekly = pickBest('weekly');
  if (!bestFive && !bestWeekly) return null;

  return {
    poolName: bestFive?.pool || bestWeekly?.pool || preferredPool,
    fiveHour: bestFive?.window || null,
    weekly: bestWeekly?.window || null
  };
}

function main() {
  const hookEvent = process.argv[2] || 'manual';
  const printSummary = process.argv.includes('--print');
  const stdinPayload = readStdinJson();
  const nowMs = Date.now();

  const appDataDir = resolveAppDataDir(stdinPayload);
  const pluginDataDir = resolvePluginDataDir(appDataDir);
  const bridgePath = join(pluginDataDir, 'quota-bridge.json');
  const cachePath = join(pluginDataDir, 'scan-cache.json');

  const activeConversationId = typeof stdinPayload.conversationId === 'string' ? stdinPayload.conversationId : '';
  const scanned = scanTranscripts(appDataDir, cachePath, activeConversationId, nowMs);
  const rawModel = (typeof stdinPayload.modelName === 'string' && stdinPayload.modelName !== 'auto' && stdinPayload.modelName.trim())
    ? stdinPayload.modelName.trim()
    : scanned.latestModel;
  const preferredPool = inferPoolKey(rawModel);
  const quotaSamples = readOptionalQuotaSamples(appDataDir, preferredPool, nowMs);

  const snapshot = {
    schemaVersion: 1,
    pluginVersion: PLUGIN_VERSION,
    source: quotaSamples ? 'plugin+quota' : 'plugin-transcripts',
    updatedAt: new Date(nowMs).toISOString(),
    hookEvent: stdinPayload.hookEventName || hookEvent,
    activeModel: rawModel || null,
    poolName: quotaSamples?.poolName || preferredPool,
    fiveHour: quotaSamples?.fiveHour || null,
    weekly: quotaSamples?.weekly || null,
    currentSession: scanned.currentSession,
    window5hUsage: scanned.window5hUsage,
    todayUsage: scanned.todayUsage,
    window7dUsage: scanned.window7dUsage,
    dailyUsage: scanned.dailyUsage
  };

  atomicWriteJson(bridgePath, snapshot);

  if (printSummary) {
    process.stdout.write(`${JSON.stringify(snapshot, null, 2)}\n`);
    return;
  }

  // Strictly obey Antigravity hook stdout contracts so we never interfere with agent execution.
  if (hookEvent === 'Stop' || stdinPayload.hookEventName === 'Stop') {
    process.stdout.write('{"decision":"allow"}\n');
  } else {
    process.stdout.write('{}\n');
  }
}

try {
  main();
} catch {
  if (process.argv[2] === 'Stop') {
    process.stdout.write('{"decision":"allow"}\n');
  } else {
    process.stdout.write('{}\n');
  }
}
