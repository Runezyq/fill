import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { createWorker, resumeCommand } from './tokenfield-quota-auto-resume.mjs';

const time = 1_800_000_000;
const baseJob = {
  id: 'abcdefab-0567-4001-9002-066789abcdef',
  provider: 'codex',
  prompt: '-继续当前任务\n保留已有进度。',
  target: { sessionID: 'ab45-session', workingDirectory: '/workspace' },
  createdAt: time - 1,
  expiresAt: time + 100
};

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), 'tokenfield-resume-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return {
    dir,
    queue(jobs) { writeFileSync(join(dir, 'auto-resume-queue.json'), JSON.stringify({ version: 1, jobs })); },
    status() { return JSON.parse(readFileSync(join(dir, 'auto-resume-status.json'), 'utf8')); }
  };
}

const findExecutable = name => '/fixtures/' + name;

test('builds the four headless resume command forms without a shell', () => {
  const options = { home: '/home', findExecutable };
  assert.deepEqual(resumeCommand(baseJob, options), {
    command: '/fixtures/codex', cwd: '/workspace',
    args: ['exec', 'resume', '--skip-git-repo-check', 'ab45-session', '-'], input: baseJob.prompt
  });
  assert.deepEqual(resumeCommand({ ...baseJob, target: {} }, options).args,
    ['exec', 'resume', '--skip-git-repo-check', '--last', '--all', '-']);
  const agy = { ...baseJob, provider: 'antigravity' };
  assert.deepEqual(resumeCommand(agy, options), {
    command: '/fixtures/agy', cwd: '/workspace', args: ['--resume', 'ab45-session', '--print=' + baseJob.prompt]
  });
  assert.deepEqual(resumeCommand({ ...agy, target: {} }, options).args, ['--continue', '--print=' + baseJob.prompt]);
});

test('a repeated watcher event or daemon restart cannot resend a claimed task', async t => {
  const f = fixture(t);
  f.queue([baseJob, baseJob]);
  const invocations = [];
  let finish;
  const run = invocation => { invocations.push(invocation); return new Promise(resolve => { finish = resolve; }); };
  const worker = createWorker(f.dir, { now: () => time, run, findExecutable });
  const processing = worker.drain();
  await worker.drain();
  assert.equal(invocations.length, 1);
  assert.equal(f.status().jobs[baseJob.id].state, 'running');
  finish('succeeded');
  await processing;
  assert.equal(f.status().jobs[baseJob.id].state, 'succeeded');
  await createWorker(f.dir, { now: () => time, run, findExecutable }).drain();
  assert.equal(invocations.length, 1);
});

test('manual claims, cancelled, expired, malformed and option-like session IDs never start the CLI', async t => {
  const f = fixture(t);
  const worker = createWorker(f.dir, {
    now: () => time, findExecutable, run: () => assert.fail('unexpected CLI invocation')
  });
  mkdirSync(join(f.dir, 'auto-resume-claims', baseJob.id));
  f.queue([baseJob,
    { ...baseJob, id: 'x/../../path', target: {} },
    { ...baseJob, id: 'ab12efab-0567-4001-9002-066789abcdef', disposition: 'cancelled' },
    { ...baseJob, id: 'ab34efab-0567-4001-9002-066789abcdef', expiresAt: time },
    { ...baseJob, id: 'ab56efab-0567-4001-9002-066789abcdef', target: { sessionID: '--continue' } }
  ]);
  worker.publish();
  await worker.drain();
  assert.deepEqual(f.status().jobs, {});
  assert.equal(f.status().heartbeat, time);
});

test('an interrupted run remains terminal and a missing client produces a receipt', async t => {
  const f = fixture(t);
  const unavailable = { ...baseJob, id: 'ab34efab-0567-4001-9002-066789abcdef', provider: 'antigravity' };
  f.queue([baseJob, unavailable]);
  writeFileSync(join(f.dir, 'auto-resume-status.json'), JSON.stringify({
    version: 1, heartbeat: time - 2, jobs: { [baseJob.id]: { state: 'running', updatedAt: time - 2 } }
  }));
  const worker = createWorker(f.dir, { now: () => time, findExecutable: () => null });
  await worker.drain();
  assert.equal(f.status().jobs[baseJob.id].state, 'interrupted');
  assert.equal(f.status().jobs[unavailable.id].state, 'unavailable');
});

test('guided Antigravity requires matching Google account, pool, fresh receipt and pinned session', async t => {
  const f = fixture(t);
  const calls = [];
  const run = async invocation => { calls.push(invocation); return 'succeeded'; };
  const worker = createWorker(f.dir, { now: () => time, run, findExecutable });
  const window = remainingPercent => ({
    remainingPercent, observedAt: new Date((time - 2) * 1000).toISOString(),
    resetsAt: new Date((time + 6000) * 1000).toISOString()
  });
  const account = 'ab12cd34';
  const pool = { id: '3p', fiveHour: window(25), weekly: window(25) };
  const target = { sessionID: 'c8b1ebf4-a5eb-4b26-a9e1-e45d495f99b9' };
  const variants = [
    { id: 'gemini' }, { weekly: window(0) }, { fiveHour: null }, { fiveHour: { ...window(50), observedAt: '' } },
    { active: 'ab12cd35' }, { busy: 1 }, { receipt: 'failed' }, { age: 90 }, {}
  ];
  for (let i = 0; i < variants.length; i++) {
    const change = variants[i];
    const id = String(i) + baseJob.id.slice(1);
    writeFileSync(join(f.dir, 'account-helper-status.json'), JSON.stringify({
      handoffVersion: 1, heartbeat: time, antigravityActiveFingerprint: change.active ?? account,
      antigravityBusyCount: change.busy ?? 0,
      receipts: { [id]: { state: change.receipt ?? 'succeeded', action: 'switchAntigravityGuided', fingerprint: account,
                          updatedAt: time - (change.age ?? 0) } },
      antigravityAccountQuotas: { [account]: { pools: [{ ...pool, ...change }] } }
    }));
    f.queue([{ ...baseJob, id, provider: 'antigravity', handoffAccount: account, handoffPool: '3p',
               expiresAt: time + 27, target }]);
    await worker.drain();
    assert.equal(calls.length, i === variants.length - 1 ? 1 : 0);
  }
  assert.deepEqual(calls[0].args.slice(0, 3), ['--conversation', target.sessionID, '--sandbox']);
});

test('disabling activity suspends the queue, and enabling never replays an old job', async t => {
  const f = fixture(t);
  const policy = (activity, activitySince) => writeFileSync(join(f.dir, 'module-runtime.json'),
    JSON.stringify({ version: 1, activity, activitySince, accounts: false, accountsSince: 0 }));
  let executed = 0;
  const worker = createWorker(f.dir, { now: () => time, findExecutable, run: async () => { executed++; return 'succeeded'; } });
  f.queue([baseJob]);
  policy(false, 0);
  await worker.drain();
  assert.equal(executed, 0);
  policy(true, time - 0.5);
  await worker.drain();
  assert.equal(executed, 0);
  f.queue([{ ...baseJob, createdAt: time }]);
  await worker.drain();
  assert.equal(executed, 1);
});
