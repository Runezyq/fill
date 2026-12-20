import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync, readdirSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const site = join(root, 'site');
const read = file => readFileSync(file, 'utf8');
const html = read(join(site, 'index.html'));
const release = JSON.parse(read(join(site, 'version.json')));

test('navigation, icon references and controls resolve to exactly one element', () => {
  const ids = [...html.matchAll(/\sid="([^"]+)"/g)].map(match => match[1]);
  assert.equal(ids.length, new Set(ids).size, 'Duplicate IDs can silently redirect labels and page updates');
  for (const [, id] of html.matchAll(/(?:href="#|aria-controls="|aria-labelledby=")([^"]+)"/g)) {
    assert.ok(ids.includes(id), 'Missing target ' + id);
  }
  for (const [, id] of html.matchAll(/data-page="([^"]+)"/g)) {
    assert.ok(html.includes('class="pane" id="' + id + '"'), 'Missing preview ' + id);
  }
});

test('release manifest, website and both readmes point to the same published build', () => {
  const { version, build, sha256, downloadURL } = release;
  assert.match(sha256, /^[0-9a-f]{64}$/);
  assert.ok(Number.isSafeInteger(build) && build > 0);
  assert.match(version, /^[0-9]+\.[0-9]+\.[0-9]+(?:beta[0-9]+)?$/);
  const url = new URL(downloadURL);
  const owner = url.pathname.split('/')[1];
  assert.match(owner, /^[a-z\d-]+$/i);
  assert.equal(downloadURL, 'https://github.com/' + owner + '/fill/releases/download/v' + version +
    '/Fill-' + version + '-macOS-arm64.dmg');
  for (const page of [html, read(join(root, 'README.md')), read(join(root, 'README.en.md'))]) {
    assert.ok(page.includes(downloadURL));
    assert.ok(page.includes(owner.toLowerCase() + '/tap/fill'));
    const urls = page.match(/https:\/\/[^"\s)]+\.dmg/g) ?? [];
    assert.ok(urls.every(url => url === downloadURL));
  }
});

test('the subpath deployment includes local resources and every profile-card variant', () => {
  const style = read(join(site, 'styles.css'));
  const refs = [...html.matchAll(/(?:href|src)="([^"#?]+)"/g)].map(match => match[1]);
  const urls = [...style.matchAll(/url\(["']?([^"')]+)/g)].map(match => match[1]);
  const sheets = [];
  for (const kind of ['stats', 'daily']) {
    for (const locale of ['', '-en']) for (const theme of ['', '-dark']) {
      sheets.push('assets/sample-' + kind + locale + theme + '.svg');
    }
  }
  const ledger = [...refs, ...urls, ...sheets, 'assets/app-icon-dark.png', 'assets/cover.png'];
  for (const path of ledger) {
    if (path.startsWith('https://')) continue;
    if (path.startsWith('#')) {
      assert.ok(['#optical-rail', '#optical-panel'].includes(path), 'Unexpected local optical effect ' + path);
      continue;
    }
    assert.ok(resolve(site, path).startsWith(site + '/'), 'Use a path relative to the website root');
    assert.ok(existsSync(join(site, path)), 'Missing asset ' + path);
  }
  assert.match(html, /<img [^>]*src="assets\/deck\.webp"/);
  assert.ok(readdirSync(join(site, 'assets')).every(name => !/\s\d+\./.test(name)));
  assert.doesNotMatch(html, /<(?:script|img|iframe)\s[^>]*src="(?:https?:)?\/\//);
});

test('the app, site, and release use the same project and version', () => {
  const url = new URL(release.downloadURL);
  const [owner, name] = url.pathname.split('/').slice(1);
  const project = 'https://github.com/' + owner + '/' + name;
  const homepage = 'https://' + owner.toLowerCase() + '.github.io/' + name + '/';
  for (const source of ['App/DesktopCommands.swift', 'Features/Settings/AppInformationViews.swift']) {
    const text = read(join(root, 'native-ios/Tokenfield', source));
    assert.ok(text.includes(project + '"'));
    assert.ok(text.includes(homepage + '"'));
  }
  assert.ok(read(join(root, 'native-ios/Tokenfield/Services/Pro/AppUpdateService.swift')).includes(homepage + 'version.json'));
  const pbx = read(join(root, 'native-ios/Tokenfield.xcodeproj/project.pbxproj'));
  assert.ok(pbx.includes('CURRENT_PROJECT_VERSION = ' + release.build + ';'));
  assert.ok(pbx.includes('MARKETING_VERSION = ' + release.version + ';'));
  assert.ok(html.includes('href="' + homepage + '"'));
  assert.ok(html.includes(release.version + ' · Build ' + release.build));
  assert.doesNotMatch(html, /previous (?:mac )?beta|旧版下载|已发布的旧版/i);
});
