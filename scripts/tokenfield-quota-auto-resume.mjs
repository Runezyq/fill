#!/usr/bin/env node
import { spawn } from 'node:child_process';
import { constants, accessSync, existsSync, mkdirSync, readFileSync, renameSync, rmdirSync, statSync, watch, writeFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { isAbsolute, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const modulePolicyName = 'module-runtime.json';

function allowsResume(dir, job = null) {
  const file = join(dir, modulePolicyName);
  if (!existsSync(file)) return true;
  const state = readJSON(file);
  if (state?.version !== 1 || state.activity !== true || !Number.isFinite(state.activitySince)) return false;
  if (!job) return true;
  if (job.handoffAccount && (state.accounts !== true || !(job.createdAt >= state.accountsSince))) return false;
  return job.createdAt >= state.activitySince;
}

const queueName = 'auto-resume-queue.json';
const statusName = 'auto-resume-status.json';
const claimsName = 'auto-resume-claims';
const heartbeatInterval = 10_000;
const receiptLifetime = 8 * 86400;
const providers = ['codex', 'antigravity'];
const uuidPattern = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i;
const sessionPattern = /^[a-z0-9][a-z0-9._:-]{0,127}$/i;
const nowSeconds = () => Date.now() / 1000;

function readJSON(path) {
  try {
    return JSON.parse(readFileSync(path, 'utf8'));
  } catch {
    return null;
  }
}

function atomicJSON(path, data) {
  const temporary = path + '.' + process.pid + '.tmp';
  writeFileSync(temporary, JSON.stringify(data), { mode: 0o600 });
  renameSync(temporary, path);
}

function validJob(job, now) {
  return typeof job?.id === 'string' && uuidPattern.test(job.id) &&
    providers.includes(job.provider) && job.disposition == null &&
    (job.handoffAccount == null || (/^[a-f0-9]{8,16}$/.test(job.handoffAccount) &&
      uuidPattern.test(job.target?.sessionID) && job.expiresAt - job.createdAt <= 30.01 &&
      (job.provider === 'codex' ? typeof job.target?.workingDirectory === 'string' :
        typeof job.handoffPool === 'string' && /^[a-z0-9-]{1,40}$/.test(job.handoffPool)))) &&
    Number.isFinite(job.createdAt) && Number.isFinite(job.expiresAt) &&
    job.createdAt <= now && job.expiresAt > now && job.expiresAt - job.createdAt <= 180.01 &&
    typeof job.prompt === 'string' && job.prompt.trim().length > 0 && !job.prompt.includes('\0') &&
    job.target && (job.target.sessionID == null || (typeof job.target.sessionID === 'string' && sessionPattern.test(job.target.sessionID))) &&
    (job.target.workingDirectory == null || (typeof job.target.workingDirectory === 'string' && isAbsolute(job.target.workingDirectory)));
}

export function resumeCommand(job, { home = homedir(), findExecutable = locate } = {}) {
  if (job.handoffAccount != null && !uuidPattern.test(job.target?.sessionID)) return null;
  const command = findExecutable(job.provider === 'codex' ? 'codex' : 'agy');
  if (!command) return null;
  const id = job.target.sessionID;
  const cwd = job.target.workingDirectory ?? home;
  if (job.provider === 'codex') {
    return {
      command, cwd,
      args: ['exec', 'resume', '--skip-git-repo-check', ...(id ? [id] : ['--last', '--all']), '-'],
      input: job.prompt
    };
  }
  if (job.handoffAccount != null) {
    return { command, cwd, args: ['--conversation', id, '--sandbox', '--print=' + job.prompt] };
  }
  return { command, cwd, args: [...(id ? ['--resume', id] : ['--continue']), '--print=' + job.prompt] };
}

function locate(command) {
  const paths = ['/opt/homebrew/bin', join(homedir(), '.local', 'bin'), '/usr/local/bin'];
  if (command === 'codex') paths.push('/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin');
  for (const path of paths) {
    const candidate = join(path, command);
    try {
      accessSync(candidate, constants.X_OK);
      if (statSync(candidate).isFile()) return candidate;
    } catch {
      continue;
    }
  }
  return null;
}

function execute({ command, cwd, args, input }) {
  if (!statSync(cwd, { throwIfNoEntry: false })?.isDirectory()) return Promise.resolve('unavailable');
  return new Promise(resolve => {
    const child = spawn(command, args, {
      cwd, shell: false, stdio: [input === undefined ? 'ignore' : 'pipe', 'ignore', 'ignore']
    });
    child.once('error', error => resolve(['ENOENT', 'EACCES', 'ENOTDIR'].includes(error.code) ? 'unavailable' : 'failed'));
    child.once('close', code => resolve(code === 0 ? 'succeeded' : 'failed'));
    if (child.stdin) {
      child.stdin.on('error', () => {});
      child.stdin.end(input);
    }
  });
}

// A handoff cannot degrade to "last session", a different login or a stale
// switch. The two independent workers must agree on the same request UUID.
function acceptedHandoff(directory, job, time) {
  if (job.handoffAccount == null) return true;
  const status = readJSON(join(directory, 'account-helper-status.json'));
  const id = job.id.toLowerCase();
  const ack = status?.receipts?.[id];
  const guided = job.provider === 'antigravity';
  const action = guided ? 'switchAntigravityGuided' : 'persistentSwitchCodex';
  if (status?.handoffVersion !== 1 || !(time - status.heartbeat >= -1 && time - status.heartbeat <= 20) ||
      ack?.state !== 'succeeded' || ack.action !== action || ack.fingerprint !== job.handoffAccount ||
      !(time - ack.updatedAt >= -1 && time - ack.updatedAt <= 30)) return false;
  if (guided) {
    if (status.antigravityActiveFingerprint !== job.handoffAccount || status.antigravityBusyCount !== 0) return false;
  } else if (status.codexActiveFingerprint !== job.handoffAccount || status.codexSubscriptionConfirmed !== true ||
             status.activeCodexAPI || status.codexBusyCount !== 0 || status.lastDriftWarning) return false;
  const pools = status.antigravityAccountQuotas?.[job.handoffAccount]?.pools;
  const q = guided ? (Array.isArray(pools) ? pools.find(pool => pool?.id === job.handoffPool) : null)
                   : status.codexAccountQuotas?.[job.handoffAccount];
  return [q?.fiveHour, q?.weekly].every(w => {
    const age = time - Date.parse(w?.observedAt) / 1000;
    return Number.isFinite(w?.remainingPercent) && w.remainingPercent > 0 && w.remainingPercent <= 100 &&
      age >= -1 && age <= 60 && Date.parse(w.resetsAt) / 1000 > time;
  });
}

export function createWorker(directory, { now = nowSeconds, run = execute, findExecutable = locate } = {}) {
  const queuePath = join(directory, queueName);
  const statusPath = join(directory, statusName);
  const claimsPath = join(directory, claimsName);
  mkdirSync(claimsPath, { recursive: true, mode: 0o700 });
  const saved = readJSON(statusPath);
  const receipts = new Map(Object.entries(saved?.version === 1 ? saved.jobs ?? {} : {})
    .filter(([id, receipt]) => uuidPattern.test(id) && Number.isFinite(receipt?.updatedAt)));
  const active = new Set();
  for (const [id, receipt] of receipts) {
    if (receipt.state === 'running') receipts.set(id, { state: 'interrupted', updatedAt: now() });
  }

  function publish() {
    const time = now();
    for (const [id, receipt] of receipts) {
      if (receipt.state !== 'running' && time - receipt.updatedAt > receiptLifetime) {
        // Only the empty claim corresponding to an expired receipt is eligible for cleanup.
        try { rmdirSync(join(claimsPath, id)); } catch {}
        receipts.delete(id);
      }
    }
    atomicJSON(statusPath, { version: 1, handoffVersion: 1, heartbeat: time, jobs: Object.fromEntries(receipts) });
  }

  async function drain() {
    if (!allowsResume(directory)) return;
    const queue = readJSON(queuePath);
    if (queue?.version !== 1 || !Array.isArray(queue.jobs)) return;
    await Promise.all(queue.jobs.map(async job => {
      if (!validJob(job, now()) || !allowsResume(directory, job) || active.has(job.provider)) return;
      const id = job.id.toLowerCase();
      if (receipts.has(id)) return;
      try {
        mkdirSync(join(claimsPath, id));
      } catch (error) {
        if (error.code === 'EEXIST') return;
        throw error;
      }
      // The app can cancel while the watcher is waking up. The claim is never replayed.
      const latest = readJSON(queuePath);
      if (latest?.version !== 1 || !latest.jobs?.some(item => item.id === job.id && validJob(item, now()) &&
          item.handoffAccount === job.handoffAccount && item.handoffPool === job.handoffPool && item.target?.sessionID === job.target?.sessionID &&
          item.target?.workingDirectory === job.target?.workingDirectory && item.prompt === job.prompt)) return;
      if (!allowsResume(directory, job) || !acceptedHandoff(directory, job, now())) {
        receipts.set(id, { state: 'cancelled', updatedAt: now() });
        publish();
        return;
      }
      active.add(job.provider);
      try {
        receipts.set(id, { state: 'running', updatedAt: now() });
        publish();
        let state = 'failed';
        try {
          const invocation = resumeCommand(job, { findExecutable });
          state = invocation ? await run(invocation) : 'unavailable';
        } catch {
          // A command that may already have sent a prompt is never retried automatically.
        }
        receipts.set(id, { state, updatedAt: now() });
        publish();
      } finally {
        active.delete(job.provider);
      }
    }));
  }

  return { publish, drain };
}

function start(directory) {
  let worker;
  const check = (refresh = false) => {
    if (!allowsResume(directory)) return;
    if (!worker) {
      worker = createWorker(directory);
      refresh = true;
    }
    if (refresh) worker.publish();
    worker.drain().catch(() => { process.exitCode = 1; process.exit(); });
  };
  watch(directory, (_, filename) => {
    if (filename == null || filename === queueName || filename === modulePolicyName) check(filename === modulePolicyName);
  });
  setInterval(() => check(true), heartbeatInterval);
  check();
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const directory = process.argv[2];
  if (!directory || !isAbsolute(directory)) process.exit(2);
  start(directory);
}
