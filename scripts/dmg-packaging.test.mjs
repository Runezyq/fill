import test from 'node:test';
import assert from 'node:assert/strict';
import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs';
import {homedir, tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawnSync} from 'node:child_process';

const repoRoot = fileURLToPath(new URL('..', import.meta.url));
const renderBgScript = join(repoRoot, 'scripts/render-dmg-background.swift');
const writeDsStoreScript = join(repoRoot, 'scripts/write-dmg-dsstore.py');
const buildInstallerScript = join(repoRoot, 'scripts/build-mac-installer.zsh');
const privacyScript = join(repoRoot, 'scripts/verify-release-privacy.py');

test('render-dmg-background.swift generates a headless HiDPI TIFF without builder paths', t => {
  const dir = mkdtempSync(join(tmpdir(), 'fill-dmg-bg-test-'));
  t.after(() => rmSync(dir, {recursive: true, force: true}));

  const tiffPath = join(dir, 'background.tiff');
  const png2xPath = join(dir, 'bg-2x.png');
  const render = spawnSync('/usr/bin/xcrun', ['swift', renderBgScript, tiffPath, '--png-2x', png2xPath], {
    encoding: 'utf8',
    timeout: 60_000,
  });
  assert.equal(render.status, 0, render.stderr || render.stdout);
  assert.ok(existsSync(tiffPath));
  assert.ok(existsSync(png2xPath));

  const info = spawnSync('/usr/bin/tiffutil', ['-info', tiffPath], {encoding: 'utf8'});
  assert.equal(info.status, 0, info.stderr || info.stdout);
  assert.match(info.stdout, /Image Width:\s*660\s+Image Length:\s*440/);
  assert.match(info.stdout, /Image Width:\s*1320\s+Image Length:\s*880/);

  const tiffBytes = readFileSync(tiffPath);
  const check = spawnSync('/usr/bin/python3', ['-c', `
import importlib.util, pathlib, sys
spec = importlib.util.spec_from_file_location('vrp', sys.argv[1])
m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
pats = m.path_patterns([pathlib.Path(p) for p in sys.argv[3:]])
data = pathlib.Path(sys.argv[2]).read_bytes()
sys.exit(1 if any(p in data for p in pats) else 0)
`, privacyScript, tiffPath, homedir(), repoRoot, dir], {encoding: 'utf8'});
  assert.equal(check.status, 0, 'TIFF must not contain builder local paths');
  assert.ok(tiffBytes.length > 1000);
});

test('write-dmg-dsstore.py produces a valid Bud1 .DS_Store with bwsp, icvp, alias, and 5 Iloc entries', t => {
  const dir = mkdtempSync(join(tmpdir(), 'fill-dsstore-test-'));
  t.after(() => rmSync(dir, {recursive: true, force: true}));

  mkdirSync(join(dir, '.background'), {recursive: true});
  writeFileSync(join(dir, '.background/background.tiff'), Buffer.from('TIFF-STUB'));
  mkdirSync(join(dir, '盏 · Fill.app'), {recursive: true});
  symlinkSync('/Applications', join(dir, 'Applications'));
  mkdirSync(join(dir, '安装 盏 · Fill.app'), {recursive: true});
  mkdirSync(join(dir, '卸载旧版本.app'), {recursive: true});
  mkdirSync(join(dir, '使用说明'), {recursive: true});

  const gen = spawnSync('/usr/bin/python3', [writeDsStoreScript, dir, '盏 · Fill', homedir(), repoRoot, dir], {
    encoding: 'utf8',
  });
  assert.equal(gen.status, 0, gen.stderr || gen.stdout);

  const dsStorePath = join(dir, '.DS_Store');
  assert.ok(existsSync(dsStorePath));

  const parse = spawnSync('/usr/bin/python3', ['-c', `
import json, plistlib, struct, sys
from pathlib import Path

data = Path(sys.argv[1]).read_bytes()
ver, magic, off1, root_size, off2 = struct.unpack_from('>I4sIII', data, 0)
assert ver == 1, ver
assert magic == b'Bud1', magic
assert off1 == off2, (off1, off2)

root = data[4 + off1 : 4 + off1 + root_size]
offset_count, unk = struct.unpack_from('>II', root, 0)
assert offset_count >= 3 and unk == 0
offsets = struct.unpack_from('>256I', root, 8)
pos = 8 + 256 * 4
dir_count, = struct.unpack_from('>I', root, pos); pos += 4
assert dir_count == 1
name_len, = struct.unpack_from('>B', root, pos); pos += 1
dir_name = root[pos:pos+name_len]; pos += name_len
dsdb_id, = struct.unpack_from('>I', root, pos); pos += 4
assert dir_name == b'DSDB'

# Validate free-list alignment (plain offsets divisible by 1 << k)
for k in range(32):
    fcnt, = struct.unpack_from('>I', root, pos); pos += 4
    for _ in range(fcnt):
        faddr, = struct.unpack_from('>I', root, pos); pos += 4
        assert faddr % (1 << k) == 0, (k, hex(faddr))

def read_block(bid):
    entry = offsets[bid]
    addr = entry & ~0x1f
    size = 1 << (entry & 0x1f)
    return data[4 + addr : 4 + addr + size]

dsdb = read_block(dsdb_id)
root_node, levels, rec_count, node_count, page_size = struct.unpack_from('>5I', dsdb, 0)
assert levels == 0 and node_count == 1 and page_size >= 0x1000

node = read_block(root_node)
p_val, count = struct.unpack_from('>II', node, 0)
assert p_val == 0 and count == rec_count == 8

cur = 8
parsed = {}
for _ in range(count):
    nlen, = struct.unpack_from('>I', node, cur); cur += 4
    name = node[cur:cur + nlen * 2].decode('utf-16-be'); cur += nlen * 2
    code = node[cur:cur + 4].decode('ascii'); cur += 4
    dtype = node[cur:cur + 4].decode('ascii'); cur += 4
    if dtype == 'blob':
        blen, = struct.unpack_from('>I', node, cur); cur += 4
        val = node[cur:cur + blen]; cur += blen
    elif dtype == 'long':
        val, = struct.unpack_from('>I', node, cur); cur += 4
    else:
        raise AssertionError(dtype)
    parsed[f'{name}:{code}'] = (dtype, val)

bwsp = plistlib.loads(parsed['.:bwsp'][1])
icvp = plistlib.loads(parsed['.:icvp'][1])
assert bwsp['WindowBounds'] == '{{220, 160}, {660, 468}}'
assert bwsp['ShowToolbar'] is False and bwsp['ShowSidebar'] is False
assert icvp['backgroundType'] == 2
assert icvp['iconSize'] == 96.0
alias = icvp['backgroundImageAlias']
assert isinstance(alias, bytes) and len(alias) >= 150
recsize, aver, akind = struct.unpack_from('>HHH', alias, 4)
assert recsize == len(alias) and aver == 2 and akind == 0
assert parsed['.:vSrn'] == ('long', 1)

ilocs = {}
for key, (dt, val) in parsed.items():
    if key.endswith(':Iloc'):
        assert dt == 'blob' and len(val) == 16
        x, y, f1, f2 = struct.unpack('>IIII', val)
        ilocs[key[:-5]] = [x, y]

print(json.dumps(ilocs, ensure_ascii=False))
`, dsStorePath], {encoding: 'utf8'});

  assert.equal(parse.status, 0, parse.stderr || parse.stdout);
  const ilocs = JSON.parse(parse.stdout);
  assert.deepEqual(ilocs, {
    '盏 · Fill.app': [175, 176],
    'Applications': [485, 176],
    '安装 盏 · Fill.app': [200, 366],
    '卸载旧版本.app': [330, 366],
    '使用说明': [460, 366],
  });
});

test('build-mac-installer.zsh builds a signed arm64 installer that passes privacy checks', t => {
  const dir = mkdtempSync(join(tmpdir(), 'fill-installer-build-'));
  t.after(() => rmSync(dir, {recursive: true, force: true}));

  const build = spawnSync('/bin/zsh', [buildInstallerScript, dir, '1.1.4', '7'], {
    encoding: 'utf8',
    timeout: 180_000,
  });
  assert.equal(build.status, 0, build.stderr || build.stdout);

  const appPath = join(dir, '安装 盏 · Fill.app');
  const execPath = join(appPath, 'Contents/MacOS/FillInstaller');
  assert.ok(existsSync(execPath));

  const verifySign = spawnSync('/usr/bin/codesign', ['--verify', '--deep', '--strict', appPath], {encoding: 'utf8'});
  assert.equal(verifySign.status, 0, verifySign.stderr || verifySign.stdout);

  const verifyArch = spawnSync('/usr/bin/lipo', [execPath, '-verify_arch', 'arm64'], {encoding: 'utf8'});
  assert.equal(verifyArch.status, 0, verifyArch.stderr || verifyArch.stdout);

  const privacy = spawnSync('/usr/bin/python3', [privacyScript, dir, repoRoot, join(repoRoot, '.build')], {
    encoding: 'utf8',
  });
  assert.equal(privacy.status, 0, privacy.stderr || privacy.stdout);
});
