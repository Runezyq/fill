import assert from 'node:assert/strict';
import { test } from 'node:test';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdir, mkdtemp, readFile, readdir, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseQuota, refresh } from '../antigravity-plugin/tokenfield-quota/scripts/refresh-account-quota.mjs';

const bucket = (id, fraction, reset) => ({ id, window: id.split('-').at(-1), remaining_fraction: fraction, reset_time: reset });
const success = (...buckets) => ({
  status: 'SUCCESS', command: {name: 'usage',data: { groups: [{buckets}] }},
  num_turns: 0, usage: { total_tokens: 0, input_tokens: 0 }
});
const time = '2026-12-20T01:20:07.612Z';
const reset = '2026-12-20T09:20:33+08:00';
const valid = success(bucket('gemini-weekly', .008, reset),bucket('3p-5h', 1, null),
                      bucket('gemini-5h', 1, null),bucket('3p-weekly', .902, null));
const read = async path => JSON.parse(await readFile(path, 'utf8'));
async function folder(t) {
  const dir = await mkdtemp(join(tmpdir(), 'tf-agy-'));
  t.after(() => rm(dir, { recursive:true, force:true }));
  return dir;
}

test('4 independent windows, time zones, null resets and sub-percent remaining', () => {
  const [gemini, third] = parseQuota(valid,time).pools;
  assert.equal(gemini.id, 'gemini');
  assert.equal(third.id, '3p');
  assert.equal(gemini.weekly.remainingPercent, .8);
  assert.equal(gemini.weekly.resetsAt, '2026-12-20T01:20:33.000Z');
  assert.equal(third.weekly.remainingPercent, 90.2);
  assert.equal(third.fiveHour.resetsAt, null);
  assert.equal(gemini.fiveHour.observedAt, time);
  assert.equal(parseQuota(success(bucket('3p-5h',0,null)),time).pools[0].fiveHour.remainingPercent,0);
  assert.ok(parseQuota(success(bucket('gemini-5h',.000001,null)),time).pools[0].fiveHour.remainingPercent > 0);
});

test('invalid, mismatched and duplicated buckets must not invent a live percentage', () => {
  for (const fraction of [undefined, null, '0.3', -1, 1.1, NaN, Infinity]) {
    assert.throws(() => parseQuota(success(bucket('gemini-5h',fraction,null)),time), /invalid/);
  }
  assert.throws(() => parseQuota(success({...bucket('3p-5h',1,null),window:'weekly'}),time),/invalid/);
  assert.throws(() => parseQuota(success(bucket('gemini-5h',1,'2026-12-20 03:00:00')),time),/invalid/);
  assert.throws(() => parseQuota(success(bucket('gemini-5h',1,'2026-12-21T00:00:00Z')),time),/invalid/);
  assert.throws(() => parseQuota(success(bucket('3p-5h',0,null),bucket('3p-5h',1,null)),time),/conflict/);
  assert.throws(() => parseQuota(success(bucket('somewhere-5h',1,null)),time),/unclassified/);
  assert.throws(() => parseQuota({...valid,num_turns:1},time),/invalid/);
  assert.throws(() => parseQuota({...valid,usage:{total_tokens:1}},time),/invalid/);
  const group=parseQuota(success(bucket('3p-weekly', .7, null)),time).pools;
  assert.equal(group.length,1);
  assert.equal(group[0].fiveHour,undefined);
});

test('failed attempts keep the original bytes and publish only a fixed reason, then recover', async t => {
  const dir=await folder(t);
  const path=join(dir,'account-quota.json'),status=join(dir,'account-quota-status.json');
  assert.equal(await refresh(dir,async()=>valid), null);
  const prior=await readFile(path,'utf8');
  assert.equal((await stat(path)).mode & 0o777,0o600);
  for (const [reason,error] of [
    ['notInstalled',{code:'ENOENT'}],['unreadable',{code:'EACCES'}],['timeout',{killed:true}],
    ['signedOut',{stderr:'401 test-secret'}],['offline',{stderr:'ENOTFOUND test-secret'}],
    ['rateLimited',{stderr:'429 test-secret'}],['invalid',new SyntaxError('test-secret')],
    ['commandFailed',{stderr:'unexpected test-secret'}]
  ]) {
    assert.equal(await refresh(dir,async()=>{ throw error; }),reason);
    assert.equal(await readFile(path,'utf8'),prior);
    const entry=await read(status);
    assert.deepEqual(Object.keys(entry).sort(),['attemptedAt','reason','schemaVersion']);
    assert.equal(entry.reason,reason);
    assert.ok(!JSON.stringify(entry).includes('test-secret'));
    assert.equal((await stat(status)).mode & 0o777,0o600);
  }
  assert.equal(await refresh(dir,async()=>success(bucket('3p-5h',.7,null))), null);
  assert.deepEqual(await readdir(dir),['account-quota.json']);
  assert.equal((await read(path)).pools[0].fiveHour.remainingPercent,70);
});

test('older success or failure cannot overwrite a newer attempt',async t=>{
  const dir=await folder(t);
  const older=Date.now()-100;
  await refresh(dir,async()=>valid);
  assert.equal(await refresh(dir,async()=>success(bucket('3p-5h',0,null)),older),'superseded');
  assert.equal(await refresh(dir,async()=>{throw new Error('stale');},older),'superseded');
  assert.deepEqual(await readdir(dir),['account-quota.json']);
  assert.equal((await read(join(dir,'account-quota.json'))).pools[1].fiveHour.remainingPercent,100);
});

test('bridge picks one family before either window, rejects unknown models and missing samples',async t=>{
  const dir=await folder(t);
  const script=fileURLToPath(new URL('../antigravity-plugin/tokenfield-quota/scripts/sync-quota.mjs',import.meta.url));
  const plugin=join(dir,'plugin_data','tokenfield-quota');
  const sampleDir=join(dir,'plugin_data','agy-powertools');
  await mkdir(sampleDir,{recursive:true});
  const entry=(id,fraction)=>({id,checkpoints:[{fraction,atMs:Date.now()-3000}]});
  await writeFile(join(sampleDir,'quota-samples.json'),JSON.stringify([
    entry('root::gemini-5h',.12), entry('root::3p-weekly',.91),
    entry('root::gemini-weekly',null),entry('root::claude-5h',1.2),entry('root::unknown-5h',0)
  ]));
  const readModel=modelName=>JSON.parse(execFileSync(process.execPath,[script,'manual','--print'],{
    encoding:'utf8',cwd:dir,env:{HOME:dir,PLUGIN_DATA:plugin,PATH:process.env.PATH},
    input:JSON.stringify({modelName})
  }));
  const g=readModel('Gemini Pro');
  assert.equal(g.fiveHour.remainingPercent,12); assert.equal(g.weekly,null);
  for (const model of ['Claude','gpt-5']) {
    const c=readModel(model); assert.equal(c.weekly.remainingPercent,91); assert.equal(c.fiveHour,null);
  }
  assert.equal(readModel('other').fiveHour,null);
  assert.equal(readModel('other').weekly,null);
});

test('optional samples cannot mix profiles or revive conflicting or invalid readings',async t=>{
  const dir=await folder(t);
  const script=fileURLToPath(new URL('../antigravity-plugin/tokenfield-quota/scripts/sync-quota.mjs',import.meta.url));
  const plugin=join(dir,'plugin_data','tokenfield-quota');
  const sampleDir=join(dir,'plugin_data','agy-powertools');
  await mkdir(sampleDir,{recursive:true});
  const stamp=Date.now()-1000;
  const entry=(id,fraction=.34,extra={})=>({id,checkpoints:[{fraction,atMs:stamp}],...extra});
  const readBridge=async (...records)=>{
    await writeFile(join(sampleDir,'quota-samples.json'),JSON.stringify(records));
    const output=execFileSync(process.execPath,[script,'manual','--print'],{
      encoding:'utf8',cwd:dir,env:{HOME:dir,PLUGIN_DATA:plugin,PATH:process.env.PATH},
      input:JSON.stringify({modelName:'Gemini Pro'})
    });
    assert.ok(!output.includes('profile_'));
    return JSON.parse(output);
  };
  const good=entry('profile_a::gemini-5h');
  const inactive=await readBridge(good,entry('profile_b::gemini-weekly',.77,{active:false}));
  assert.equal(inactive.fiveHour.remainingPercent,34);
  assert.equal(inactive.weekly,null);
  const mixed=await readBridge(good,entry('profile_b::gemini-weekly'));
  assert.equal(mixed.fiveHour,null);
  assert.equal(mixed.weekly,null);
  const conflict=await readBridge(good,entry(good.id,.87),entry('profile_a::gemini-weekly'));
  assert.equal(conflict.fiveHour,null);
  assert.equal(conflict.weekly.remainingPercent,34);
  for (const resetTimeMs of ['invalid',1e25,stamp+9*3600000]) {
    assert.equal((await readBridge({...good,resetTimeMs})).fiveHour,null);
  }
});

test('sidecar --once runs only usage --json, preserves good data on CLI failure and recovers', async t=>{
  const home=await folder(t);
  const script=fileURLToPath(new URL('../antigravity-plugin/tokenfield-quota/scripts/refresh-account-quota.mjs',import.meta.url));
  const cli=join(home,'mock agy.mjs');
  const plugin=join(home,'data','plugin_data','tokenfield-quota');
  const goodPath=join(plugin,'account-quota.json');
  const statusPath=join(plugin,'account-quota-status.json');
  await writeFile(cli, [
    '#!/usr/bin/env node',
    'import assert from "node:assert/strict";',
    'assert.deepEqual(process.argv.slice(2),["usage","--json"]);',
    'import { realpathSync } from "node:fs";',
    'assert.equal(realpathSync(process.cwd()),realpathSync(process.env.HOME));',
    'if(process.env.MODE==="expired"){console.error("401 invalid_grant private-value");process.exit(1);}',
    'if(process.env.MODE==="invalid"){console.log("not JSON private-value");process.exit(0);}',
    'console.log(process.env.RESULT);'
  ].join('\n'), {mode:0o700});
  const run=(mode,result=valid)=>spawnSync(process.execPath,[script,'--once'],{
    cwd:home,encoding:'utf8',timeout:12000,
    env:{HOME:home,PATH:process.env.PATH,MODE:mode,RESULT:JSON.stringify(result),
         TOKENFIELD_AGY_APP_DATA_DIR:join(home,'data'),TOKENFIELD_AGY_USAGE_CLI:cli}
  });
  const first=run('ok');
  assert.equal(first.status,0,first.stderr);
  assert.equal(first.stdout,'');
  const original=await readFile(goodPath,'utf8');
  assert.equal(JSON.parse(original).pools[1].weekly.remainingPercent,90.2);
  for (const [mode,code] of [['expired','signedOut'],['invalid','invalid']]) {
    const failed=run(mode);
    assert.equal(failed.status,1);
    assert.ok(!failed.stderr.includes('private-value') && !failed.stdout);
    assert.equal(await readFile(goodPath,'utf8'), original);
    assert.equal((await read(statusPath)).reason,code);
  }
  const final=run('recovery',success(bucket('3p-weekly',.85,null),bucket('gemini-5h',.01,null)));
  assert.equal(final.status,0,final.stderr);
  assert.deepEqual(await readdir(plugin),['account-quota.json']);
  assert.equal((await read(goodPath)).pools[1].weekly.remainingPercent,85);
});
