#!/usr/bin/env node
import { execFile } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { existsSync } from 'node:fs';
import { lstat, mkdir, readFile, rename, rm, writeFile } from 'node:fs/promises';
import { homedir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';
import { setTimeout as wait } from 'node:timers/promises';
import { promisify } from 'node:util';

const run = promisify(execFile);
const interval = 60_000;
const cli = process.env.TOKENFIELD_AGY_USAGE_CLI
  || ['/opt/homebrew/bin/agy', '/usr/local/bin/agy', join(homedir(), '.local', 'bin', 'agy')].find(existsSync)
  || 'agy';
const appData = resolve(process.env.TOKENFIELD_AGY_APP_DATA_DIR || join(homedir(), '.gemini', 'antigravity'));
const destination = join(appData, 'plugin_data', 'tokenfield-quota');

class QuotaFailure extends Error {}

function failureCode(error) {
  if (error instanceof QuotaFailure) return error.message;
  if (error instanceof SyntaxError || error?.code === 'ERR_CHILD_PROCESS_STDIO_MAXBUFFER') return 'invalid';
  if (error?.code === 'ENOENT') return 'notInstalled';
  if (error?.code === 'EACCES' || error?.code === 'EPERM') return 'unreadable';
  if (error?.killed || error?.code === 'ETIMEDOUT') return 'timeout';
  // Only the fixed category crosses the process boundary. Never log or store the command output.
  const hint = String(error?.stderr ?? '').slice(0, 4096);
  if (/\b401\b|unauthenticated|sign in|not logged in|login required|invalid_grant/i.test(hint)) return 'signedOut';
  if (/\b429\b|too many requests|resource_exhausted/i.test(hint)) return 'rateLimited';
  if (/timeout|timed out|deadline_exceeded/i.test(hint)) return 'timeout';
  if (/ENOTFOUND|EAI_AGAIN|ECONN|offline|network|no such host|unable to connect/i.test(hint)) return 'offline';
  return 'commandFailed';
}

function resetDate(value, kind, time) {
  if (value == null || value === '' || value === '0001-01-01T00:00:00Z') return null;
  if (typeof value !== 'string' || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?(?:Z|[+-]\d\d:\d\d)$/.test(value)) {
    throw new QuotaFailure('invalid');
  }
  const ms = Date.parse(value);
  const horizon = kind === '5h' ? 6 * 3600000 : 8 * 86400000;
  if (!Number.isFinite(ms) || ms > time + horizon) throw new QuotaFailure('invalid');
  return new Date(ms).toISOString();
}

export function parseQuota(result, observedAt) {
  if (result?.status !== 'SUCCESS') {
    const reason = failureCode({ stderr: result?.error?.message ?? result?.error });
    throw new QuotaFailure(reason);
  }
  if (result.command?.name !== 'usage' || result.num_turns !== 0 || result.usage?.total_tokens !== 0
      || Object.values(result.usage).some(value => value !== 0)
      || !Array.isArray(result.command?.data?.groups)) throw new QuotaFailure('invalid');
  const pools = new Map();
  const time = Date.parse(observedAt);
  for (const group of result.command.data.groups) {
    if (!Array.isArray(group?.buckets)) continue;
    for (const bucket of group.buckets) {
      const match = typeof bucket?.id === 'string' && /^(gemini|3p|claude-gpt)-(5h|weekly)$/i.exec(bucket.id);
      if (!match) continue; // Unknown groups may have incompatible units.
      const id = match[1].toLowerCase() === 'gemini' ? 'gemini' : '3p';
      const kind = match[2].toLowerCase();
      const fraction = bucket.remaining_fraction;
      if (kind !== bucket.window || !Number.isFinite(fraction) || fraction < 0 || fraction > 1) {
        throw new QuotaFailure('invalid');
      }
      const pool = pools.get(id) ?? { id };
      const key = kind === '5h' ? 'fiveHour' : 'weekly';
      const remainingPercent = Number((fraction * 100).toPrecision(15));
      const resetsAt = resetDate(bucket.reset_time, kind, time);
      if (pool[key] && (pool[key].remainingPercent !== remainingPercent || pool[key].resetsAt !== resetsAt)) {
        throw new QuotaFailure('conflict');
      }
      pool[key] = { remainingPercent, usedPercent: Number((100 - remainingPercent).toPrecision(15)), resetsAt, observedAt };
      pools.set(id, pool);
    }
  }
  if (!pools.size) throw new QuotaFailure(result.command.data.groups.length ? 'unclassified' : 'empty');
  return { schemaVersion: 1, updatedAt: observedAt, pools: ['gemini', '3p'].flatMap(id => pools.get(id) ?? []) };
}

async function atomicJSON(path, value) {
  const temporary = join(dirname(path), '.account-quota-' + randomUUID() + '.tmp');
  try {
    await writeFile(temporary, JSON.stringify(value) + '\n', { flag: 'wx', mode: 0o600 });
    await rename(temporary, path);
  } finally {
    await rm(temporary, { force: true });
  }
}

async function newer(path, started) {
  try {
    const info = await lstat(path);
    if (!info.isFile() || info.size > 262144) return false;
    const doc = JSON.parse(await readFile(path, 'utf8'));
    const when = Date.parse(doc.attemptedAt ?? doc.updatedAt);
    return when > started && when <= Date.now();
  } catch { return false; }
}

async function query() {
  const { stdout } = await run(cli, ['usage', '--json'], {
    cwd: homedir(), encoding: 'utf8', timeout: 8000, killSignal: 'SIGKILL', maxBuffer: 1024 * 1024
  });
  return JSON.parse(stdout);
}

export async function refresh(directory = destination, read = query, started = Date.now()) {
  const output = join(directory, 'account-quota.json');
  const status = join(directory, 'account-quota-status.json');
  await mkdir(directory, { recursive: true, mode: 0o700 });
  if (!(await lstat(directory)).isDirectory() || !(await lstat(dirname(directory))).isDirectory()) {
    throw new QuotaFailure('unreadable');
  }
  let result;
  let reason;
  try {
    const answer = await read();
    result = parseQuota(answer, new Date().toISOString());
  } catch (error) { reason = failureCode(error); }

  if (await newer(output, started) || await newer(status, started)) return 'superseded';
  if (reason) {
    await atomicJSON(status, { schemaVersion: 1, attemptedAt: new Date().toISOString(), reason });
    return reason;
  }
  await atomicJSON(output, result);
  // The reader ignores a failure older than a later successful measurement.
  await rm(status, { force: true });
  return null;
}

async function main() {
  const once = process.argv.includes('--once');
  let previous;
  do {
    const started = Date.now();
    const issue = await refresh().catch(() => 'unreadable');
    if (issue && issue !== 'superseded') {
      if (issue !== previous) console.error('Antigravity 额度暂不可用，已保留上次读数。原因代码 ' + issue);
      if (once) process.exitCode = 1;
    }
    previous = issue;
    if (!once) await wait(Math.max(0, interval - (Date.now() - started)));
  } while (!once);
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) await main();
