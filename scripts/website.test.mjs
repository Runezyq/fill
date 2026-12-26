import { formatRelease } from '../.github/release-notes.mjs';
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
    assert.ok(urls.every(u => u === downloadURL));
  }
});

test('the subpath deployment includes local resources, zero external scripts, and zero legacy 3D bowls', () => {
  const style = read(join(site, 'styles.css'));
  const refs = [...html.matchAll(/(?:href|src)="([^"#?]+)(?:\?[^"]*)?"/g)].map(match => match[1]);
  const urls = [...style.matchAll(/url\(["']?([^"')]+)/g)].map(match => match[1]);
  const sheets = [];
  for (const kind of ['stats', 'daily']) {
    for (const locale of ['', '-en']) for (const theme of ['', '-dark']) {
      sheets.push('assets/sample-' + kind + locale + theme + '.svg');
    }
  }
  const ledger = [...refs, ...urls, ...sheets, 'assets/app-icon-dark.png', 'assets/cover.png', 'assets/mark-dark.svg'];
  for (const path of ledger) {
    if (path.startsWith('https://')) continue;
    assert.ok(resolve(site, path).startsWith(site + '/'), 'Use a path relative to the website root');
    assert.ok(existsSync(join(site, path)), 'Missing asset ' + path);
  }
  assert.ok(readdirSync(join(site, 'assets')).every(name => !/\s\d+\./.test(name)));
  assert.doesNotMatch(html, /<(?:script|img|iframe)\s[^>]*src="(?:https?:)?\/\//);
  assert.doesNotMatch(html + style, /assets\/water\/|assets\/deck\.webp|bowl\.webp|waterside\.webp|drop\.webp/);
});

function verifyVersions(pbx, changelog, published, publishing) {
  const headings = [...changelog.matchAll(/^## (\[Unreleased\] )?盏 · Fill (\d+\.\d+\.\d+)（Build (\d+)）/gm)];
  assert.ok(headings.length);
  const [, pending, version, build] = headings[0];
  const stable = headings[pending ? 1 : 0];
  assert.ok(stable && !stable[1]);
  assert.equal(stable[2], published.version);
  assert.equal(Number(stable[3]), published.build);
  if (pending) {
    assert.ok(!publishing, 'Review the public manifest and remove the pending marker before releasing.');
    assert.ok(Number(build) > published.build);
    const old = published.version.split('.').map(Number);
    const next = version.split('.').map(Number);
    const changed = next.findIndex((n, i) => n !== old[i]);
    assert.ok(changed === -1 || next[changed] > old[changed]);
  }
  for (const [field, expected] of [['CURRENT_PROJECT_VERSION', build], ['MARKETING_VERSION', version]]) {
    const all = [...pbx.matchAll(new RegExp(field + ' = ([^;]+);', 'g'))];
    assert.ok(all.length >= 6);
    for (const match of all) assert.equal(match[1], expected, field);
  }
}

test('reject unmarked version drift, mixed targets and pending releases', () => {
  const manifest = {version: '1.0.0', build: 10};
  const preview = '## [Unreleased] 盏 · Fill 1.0.1（Build 11）\n';
  const released = '## 盏 · Fill 1.0.0（Build 10）';
  const build = 'MARKETING_VERSION = 1.0.1; CURRENT_PROJECT_VERSION = 11;\n'.repeat(6);
  verifyVersions(build, preview + released, manifest, false);
  assert.throws(() => verifyVersions(build, released, manifest, false));
  assert.throws(() => verifyVersions(build, preview + released, manifest, true));
  assert.throws(() => verifyVersions(build.replace('11;', '10;'), preview + released, manifest, false));
  assert.throws(() => verifyVersions(build, preview + released, {...manifest, build: 9}, false));
  verifyVersions(build, preview.replace('[Unreleased] ', ''), {version: '1.0.1', build: 11}, true);
});

test('the app, site, and release follow the documented project and builds', () => {
  const url = new URL(release.downloadURL);
  const [owner, name] = url.pathname.split('/').slice(1);
  const project = 'https://github.com/' + owner + '/' + name;
  const homepage = 'https://' + owner.toLowerCase() + '.github.io/' + name + '/';
  for (const source of ['App/DesktopCommands.swift', 'Features/Settings/AppInformationViews.swift']) {
    const text = read(join(root, 'native-ios/Fill', source));
    assert.ok(text.includes(project + '"'));
    assert.ok(text.includes(homepage + '"'));
  }
  assert.ok(read(join(root, 'native-ios/Fill/Services/Pro/AppUpdateService.swift')).includes(homepage + 'version.json'));
  const pbx = read(join(root, 'native-ios/Fill.xcodeproj/project.pbxproj'));
  verifyVersions(pbx, read(join(root, 'CHANGELOG.md')), release,
    process.env.FILL_VERIFY_RELEASE === '1' || process.env.GITHUB_REF_TYPE === 'tag');
  assert.ok(html.includes('href="' + homepage + '"'));
  assert.ok(html.includes(release.version + ' · Build ' + release.build));
  assert.doesNotMatch(html, /previous (?:mac )?beta|旧版下载|已发布的旧版/i);
});

test('release template and current draft keep both languages in sync', () => {
  const changes = read(join(root, 'CHANGELOG.md'));
  const {title, body, markdown} = formatRelease(changes);
  const template = read(join(root, '.github', 'RELEASE_TEMPLATE.md'));
  assert.equal(markdown, '# ' + title + '\n\n' + body);
  assert.equal(template.split('\n')[0], '# V{{VERSION}} {{CODENAME}}');
  assert.equal(template.split('\n')[2], body.split('\n')[0]);
  assert.equal(template.split('\n---\n').at(-1), body.split('\n---\n').at(-1));
  assert.ok(existsSync(join(site, 'assets', 'app-icon.png')));
  const titleLine = '### ' + title;
  const missing = changes.replace(/(#### 更新日志\n\n)1\. [^\n]+\n/, '$1');
  const wrong = changes.replace('#### 更新日志\n\n1.', '#### 更新日志\n\n2.');
  for (const broken of [missing, wrong, changes.replace(titleLine, titleLine + ' Extra'),
                        changes.replace('#### Changelog', '#### 更新日志'),
                        changes.replace('其他修复与性能优化', '{{未填}}'),
                        changes.replace('**Other fixes and performance improvements**', '**Misc**'),
                        changes.replace('brew install --cask', 'brew upgrade'),
                        changes.replace('Runezyq/fill/main/site/assets/app-icon.png', 'unrelated/repo/main/site/assets/app-icon.png'),
                        changes.replace('**其他修复与性能优化**', '**别的主题**'),
                        changes.replace('#### Changelog', '#### Changelog\n#### Changelog'),
                        changes.replace(/(#### 更新日志\n\n1\. )[^\n]+/, '$1**English** Only English.'),
                        changes.replace('\n---\n', '\n#### Thanks\n\n---\n')]) {
    assert.throws(() => formatRelease(broken));
  }
  const sample = template.replace('V{{VERSION}} {{CODENAME}}', 'V1.2.3 Trial')
    .replace(/<!--[\s\S]*?-->/, '## Thanks\nA verified contribution.')
    .replace(/\{\{[A-Z_]+\}\}/g, 'Test').replace(/\{\{.+?\}\}/g, '测试').replace(/^#/gm, '###');
  const rendered = formatRelease('## 盏 · Fill 1.2.3（Build 45）\n\n' + sample);
  assert.ok(rendered.body.includes('\n## Thanks\n'));
  assert.ok(!formatRelease('## 盏 · Fill 1.2.3（Build 45）\n\n' +
    sample.replace('#### Thanks\nA verified contribution.\n', '')).body.includes('Thanks'));
});

test('the showcase gallery and on-demand film ship in both languages with faststart', () => {
  const mainJs = read(join(site, 'main.js'));
  const css = read(join(site, 'styles.css'));
  const video = html.match(/<video\b[^>]*>/)?.[0];
  assert.ok(video && video.includes('preload="none"') && video.includes('controls'));
  assert.doesNotMatch(video, /(?:autoplay|\ssrc=)/);
  assert.doesNotMatch(html, /(?:prefetch|preload)[^>]+\.mp4/i);
  assert.match(html, /href="#film"/);
  assert.ok(mainJs.includes('video.pause()'));
  assert.ok(css.includes('prefers-reduced-motion'));
  const shots = [...html.matchAll(/data-scene="([a-z]+)"/g)].map(match => match[1]);
  assert.deepEqual(shots, ['overview', 'activity', 'accounts', 'share', 'price', 'dark']);
  for (const language of ['zh', 'en']) {
    for (const name of shots) {
      const image = readFileSync(join(site, 'assets', 'film', name + '-' + language + '.webp'));
      assert.equal(image.toString('ascii', 8, 12), 'WEBP');
    }
    const movie = readFileSync(join(site, 'assets', 'film', 'fill-' + language + '.mp4'));
    assert.equal(movie.toString('ascii', 4, 8), 'ftyp');
    assert.ok(movie.indexOf('moov') > 0 && movie.indexOf('mdat') > movie.indexOf('moov'));
    assert.ok(html.includes('assets/film/fill-' + language + '.mp4'));
  }
});

test('the download includes its matching checksum, signing notice and release notes', () => {
  const tag = new URL(release.downloadURL).pathname.split('/')[5];
  assert.equal(tag, 'v' + release.version);
  for (const source of [html, read(join(root, 'README.md')), read(join(root, 'README.en.md'))]) {
    assert.ok(source.includes(release.downloadURL + '.sha256'));
    assert.ok(source.includes('/releases/tag/' + tag));
    assert.match(source, /未经 Apple 公证|not been notarized by Apple/);
  }
});

test('the two introductions link to real files and account for the whole sample', () => {
  for (const file of ['README.md', 'README.en.md']) {
    const body = read(join(root, file));
    assert.ok(body.includes('#film') && body.includes('#demo'));
    const figures = [...body.matchAll(/\d{1,3}(?:,\d{3}){2}/g)].map(match => Number(match[0].replaceAll(',', '')));
    assert.equal(figures.length, 3);
    assert.equal(figures[0], figures[1] + figures[2]);
    for (const [, ref] of body.matchAll(/(?:\]\(|\bsrc(?:set)?=")([^)"\s#]+)/g)) {
      if (/^https:\/\//.test(ref)) continue;
      assert.ok(existsSync(join(root, ref)), 'Missing local reference ' + ref);
    }
  }
});

test('both card themes and languages use the 30 days shown in the overview', () => {
  const total = read(join(root, 'README.md')).match(/\d{1,3}(?:,\d{3}){2}/)[0];
  for (const suffix of ['', '-dark', '-en', '-en-dark']) {
    const sample = name => read(join(site, 'assets', 'sample-' + name + suffix + '.svg'));
    const stats = sample('stats');
    const daily = sample('daily');
    assert.ok(stats.includes('>' + total + '</text>'));
    assert.equal(daily.split('data-day=').length - 1, 30);
    assert.ok(daily.includes('28 / 30'));
    assert.ok([stats, daily].every(card => card.includes('11,931,210')));
    for (const card of [stats, daily]) {
      assert.ok(card.includes('lang="' + (suffix.includes('-en') ? 'en' : 'zh-Hans') + '"'));
      assert.doesNotMatch(card, /<(?:script|foreignObject|image)\b|(?:xlink:)?href=/i);
    }
  }
});
