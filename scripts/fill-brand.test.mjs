import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync, readdirSync, mkdtempSync, rmSync, writeFileSync, symlinkSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';
import {spawnSync} from 'node:child_process';

const data = name => readFileSync(new URL('../' + name, import.meta.url));
const read = name => data(name).toString();
const json = name => JSON.parse(read(name));
const ios = 'native-ios/Fill/';
const product = '盏 · Fill';

test('system titles, helpers and installer agree on the installed application', () => {
  const names = json(ios + 'Resources/InfoPlist.xcstrings').strings;
  for (const key of ['CFBundleName', 'CFBundleDisplayName']) {
    const strings = names[key].localizations;
    assert.equal(strings['zh-Hans'].stringUnit.value, product);
    assert.equal(strings.en.stringUnit.value, 'Fill');
  }
  const config = read('native-ios/Config/FillMac.xcconfig');
  assert.ok(config.includes('FILL_MAC_DISPLAY_NAME = ' + product + '\n'));
  assert.match(config, /^FILL_MAC_BUNDLE_ID = app\.fill\.quota$/m);
  for (const file of ['scripts/install-fill-account-helper.zsh', 'scripts/install-fill-quota-auto-resume.zsh',
                      'scripts/fill-account-helper-launcher.swift', ios + 'Services/System/MacLaunchAndDockManager.swift',
                      ios + 'Services/Pro/MultiAccountStore.swift']) {
    assert.ok(read(file).includes('/Applications/' + product + '.app'), file);
  }
  assert.ok(read('打包Mac安装包.command').includes('/' + product + '.app"'));
  const settings = read('native-ios/Fill.xcodeproj/project.pbxproj');
  const versions = new Set([...settings.matchAll(/CURRENT_PROJECT_VERSION = (\d+);/g)].map(m => m[1]));
  assert.equal(versions.size, 1);
  assert.ok(read('native-ios/generate_project.py').includes('CURRENT_PROJECT_VERSION = ' + [...versions][0] + ';'));
});

test('the single-colour mark has no abandoned icon layers or broken menu templates', () => {
  const design = ios + 'QuotaLedgerIcon.icon/';
  const folders = json(design + 'icon.json').groups;
  const filenames = folders.flatMap(g => g.layers.map(layer => layer['image-name']));
  const assets = readdirSync(new URL('../' + design + 'Assets/', import.meta.url)).filter(n => !n.startsWith('.'));
  assert.deepEqual(assets.sort(), filenames.sort());
  assert.ok(filenames.length);
  assert.match(read(design + 'Assets/' + filenames[0]), /<title>Fill<\/title>/);
  const dir = ios + 'Assets.xcassets/fill-menu.imageset/';
  const menu = json(dir + 'Contents.json');
  assert.equal(menu.properties['template-rendering-intent'], 'template');
  assert.deepEqual(menu.images.map(m => m.scale), ['1x','2x','3x']);
  for (const {filename, scale} of menu.images) {
    const png = data(dir + filename);
    assert.equal(png.toString('ascii', 1, 4), 'PNG');
    for (const offset of [16, 20]) assert.equal(png.readUInt32BE(offset), 17 * parseInt(scale));
    assert.equal(png[25], 6, 'an RGBA template must retain transparency');
  }
});

test('public pages contain project links only, without profile or author metadata', () => {
  const url = new URL(json('site/version.json').downloadURL);
  const owner = url.pathname.split('/')[1].toLowerCase();
  const files = ['site/index.html', 'README.md', 'README.en.md', 'docs/BUILD.md', 'docs/BUILD.en.md'];
  for (const file of files) {
    const text = read(file);
    assert.doesNotMatch(text, /<meta\b[^>]*(?:author|creator|twitter:site)|rel=["'](?:author|me)["']|mailto:|\/(?:Users|home)\/|\/(?:private\/)?var\/(?:folders|tmp)\//i);
    for (const line of text.toLowerCase().split('\n')) {
      if (!line.includes(owner)) continue;
      const safe = line.replaceAll('https://github.com/' + owner + '/fill', '')
                       .replaceAll('https://github.com/' + owner + '/homebrew-tap', '')
                       .replaceAll('https://' + owner + '.github.io/fill/', '')
                       .replaceAll(owner + '/tap/fill', '');
      assert.ok(!safe.includes(owner), file + ' contains a non-project identity');
    }
  }
});

test('packaging removes local symbols before signing and checks the complete volume before creating a DMG', () => {
  const command = read('打包Mac安装包.command');
  const sequence = ['/usr/bin/strip -S -x', 'scripts/sign-fill-mac.zsh', 'scripts/build-mac-uninstaller.zsh',
                    'scripts/verify-release-privacy.py', '/usr/bin/hdiutil create'];
  let previous = -1;
  for (const step of sequence) {
    const position = command.indexOf(step);
    assert.ok(position > previous, step);
    previous = position;
  }
});

test('privacy check rejects private paths without printing them, unexpected links and development metadata', t => {
  const dir = mkdtempSync(join(tmpdir(), 'fill-package-'));
  t.after(() => rmSync(dir, {recursive: true, force: true}));
  const project = join(tmpdir(), 'test build á 甲', 'source');
  const derived = join(project, 'DerivedData');
  const file = join(dir, 'binary');
  const script = fileURLToPath(new URL('verify-release-privacy.py', import.meta.url));
  const inspect = (valid = false) => {
    const result = spawnSync('python3', [script, dir, project, derived], {encoding: 'utf8'});
    assert.equal(result.status, valid ? 0 : 1);
    assert.ok(!(result.stdout + result.stderr).includes(project));
  };
  symlinkSync('/Applications', join(dir, 'Applications'));
  inspect();
  for (const value of [project, project.normalize('NFD'), encodeURI(project), Buffer.from(derived, 'utf16le')]) {
    writeFileSync(file, Buffer.concat([Buffer.from([0, 34, 79]), Buffer.from(value), Buffer.from([0, 0])]));
    inspect();
  }
  writeFileSync(file, 'normal contents');
  inspect(true);
  const link = join(dir, 'alias');
  symlinkSync('binary', link);
  inspect(true);
  rmSync(link);
  symlinkSync('/Applications', link);
  inspect();
  rmSync(link);
  writeFileSync(join(dir, '.DS_Store'), '');
  inspect();
});

test('Mac sidebar selection stays neutral when the window becomes key', () => {
  const sidebar = read(ios + 'Components/WorkspaceSidebar.swift');
  const glass = read(ios + 'Components/GlassSelection.swift');
  assert.ok(!/List\(selection:|backgroundProminence|BrandPalette\.tide/.test(sidebar),
    'Focused list rows must not replace the glass highlight with the system selection fill');
  assert.ok(sidebar.includes('GlassSelectionRail('), 'Top navigation must use GlassSelectionRail');
  assert.ok(glass.includes('SelectionLens(') && glass.includes('.isSelected'));
  assert.ok(glass.includes('mouseDownCanMoveWindow'), 'Top rail must block titlebar window drag');
});

test('Mac text and logo tabs share the same moving surface behind labels', () => {
  for (const file of ['MotionSystem', 'AgentSegments']) {
    assert.ok(read(ios + 'Components/' + file + '.swift').includes('GlassSelectionRail('), file);
  }
  const glass = read(ios + 'Components/GlassSelection.swift');
  assert.ok(glass.includes('.glassEffect(') && glass.includes('accessibilityReduceTransparency'));
  assert.ok(glass.includes('accessibilityReduceMotion') && glass.includes('accessibilityAdjustableAction'));
  assert.ok(glass.includes('SelectionLens(') && !glass.includes('.drawingGroup()'));
});
