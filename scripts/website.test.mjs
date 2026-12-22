import { formatRelease } from '../.github/release-notes.mjs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';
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

// A local build may be ahead of the public DMG only when the first changelog
// entry explicitly records that exact build. Tags and release checks stay strict.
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
  const site = {version: '1.0.0', build: 10};
  const preview = '## [Unreleased] 盏 · Fill 1.0.1（Build 11）\n';
  const released = '## 盏 · Fill 1.0.0（Build 10）';
  const build = 'MARKETING_VERSION = 1.0.1; CURRENT_PROJECT_VERSION = 11;\n'.repeat(6);
  verifyVersions(build, preview + released, site, false);
  assert.throws(() => verifyVersions(build, released, site, false));
  assert.throws(() => verifyVersions(build, preview + released, site, true));
  assert.throws(() => verifyVersions(build.replace('11;', '10;'), preview + released, site, false));
  assert.throws(() => verifyVersions(build, preview + released, {...site, build: 9}, false));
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

test('the Ripple gallery has both languages and loads the film only on demand', () => {
  const gallery = read(join(site, 'ripple.js'));
  const css = read(join(site, 'ripple.css'));
  const video = html.match(/<video\b[^>]*>/)?.[0];
  assert.ok(video && video.includes('preload="none"') && video.includes('controls'));
  assert.doesNotMatch(video, /(?:autoplay|\ssrc=)/);
  assert.doesNotMatch(html, /(?:prefetch|preload)[^>]+\.mp4/i);
  assert.match(html, /href="#film"/);
  assert.ok(gallery.includes('reduce.matches'));
  assert.ok(gallery.includes('player.pause()'));
  const shots = [...html.matchAll(/data-scene="([a-z]+)"/g)].map(match => match[1]);
  assert.deepEqual(shots, ['month', 'price', 'share', 'dark']);
  for (const language of ['zh', 'en']) {
    for (const name of [...shots, 'overview']) {
      const image = readFileSync(join(site, 'assets', 'film', name + '-' + language + '.webp'));
      assert.equal(image.toString('ascii', 8, 12), 'WEBP');
    }
    const movie = readFileSync(join(site, 'assets', 'film', 'fill-' + language + '.mp4'));
    assert.equal(movie.toString('ascii', 4, 8), 'ftyp');
    assert.ok(movie.indexOf('moov') > 0 && movie.indexOf('mdat') > movie.indexOf('moov'));
    assert.ok(html.includes('assets/film/fill-' + language + '.mp4'));
  }
  assert.ok(css.includes('prefers-reduced-motion'));
  for (const file of ['bowl', 'waterside', 'drop']) {
    const name = 'assets/film/' + file + '.webp';
    assert.ok((html + css + gallery).includes(name));
    assert.ok(existsSync(join(site, name)));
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

const readAsset = name => readFileSync(new URL('../site/' + name, import.meta.url));
const script = readAsset('water.js').toString();
const noop = () => {};

function gauge({ reduced = false, decode = () => Promise.resolve(), canvas = true } = {}) {
  const jobs = new Map(), drawings = [];
  let id = 0;
  const ctx = { clearRect: noop, drawImage: (image, sx, sy) => drawings.push([image.src, sx, sy]) };
  const nodes = {
    img: { src: 'assets/water/level-22.webp' },
    canvas: { getContext: () => canvas ? ctx : null, hidden: true },
    '.instrument': { getBoundingClientRect: () => ({ bottom: 300 }) },
    '.readings': { addEventListener: noop }
  };
  const ui = {
    style: { setProperty: noop },
    toggleAttribute: (key, value) => { ui[key] = value; },
    querySelector: key => nodes[key]
  };
  const env = {
    document: { addEventListener: noop, documentElement: { hasAttribute: () => false } },
    Image: class { decode() { return decode(this.src); } },
    performance: { now: () => 0 },
    requestAnimationFrame: callback => { jobs.set(++id, callback); return id; },
    cancelAnimationFrame: key => jobs.delete(key)
  };
  runInNewContext(script, env, {filename: 'water.js'});
  const update = env.createWaterGauge(ui, { matches: reduced, addEventListener: noop });
  const tick = now => {
    const scheduled = [...jobs.values()];
    jobs.clear();
    scheduled.forEach(fn => fn(now));
  };
  return { update, ui, jobs, drawings, tick, ...nodes };
}

test('one dot per percent with independent quota windows and a native fallback', () => {
  const meters = [...html.matchAll(/<meter max="100" value="(\d+)"[^>]*>/g)];
  assert.equal(meters.length, 4);
  assert.ok(meters.every(([tag]) => !tag.includes('hidden') && tag.includes('aria-label')));
  const code = readAsset('app.js').toString();
  const section = code.slice(code.indexOf('const dotPositions'), code.indexOf('const matrices'));
  function element(name) {
    return {
      name, children: [], setAttribute(key, value) { this[key] = value; },
      append(...nodes) { this.children.push(...nodes); }
    };
  }
  const makeMatrix = runInNewContext(section + '\nquotaMatrix', {
    document: { createElementNS: (_, name) => element(name) }
  });
  const windows = meters.map(([, n]) => {
    const meter = { value: Number(n), after(chart) { this.chart = chart; } };
    const render = makeMatrix(meter);
    render();
    assert.ok(meter.hidden);
    assert.equal(meter.chart['aria-hidden'], 'true');
    const [track, fill] = meter.chart.children;
    assert.equal(new Set(track.d.split('M').slice(1)).size, 100);
    return { meter, render, count: () => fill.d.split('M').length - 1 };
  });
  const counts = windows.map(w => w.count());
  assert.deepEqual(counts, meters.map(([, n]) => Number(n)));
  for (const n of [0, 1, 99, 100, 25]) {
    windows[2].meter.value = n;
    windows[2].render();
    counts[2] = n;
    assert.deepEqual(windows.map(w => w.count()), counts);
  }
});

test('the water illustration ships its stills and animation frames alongside the static page', () => {
  const html = readAsset('index.html').toString();
  const include = html.indexOf('src="water.js"');
  assert.ok(include >= 0 && html.indexOf('src="app.js"') > include);
  for (const image of ['level-22', 'level-55', 'level-68', 'level-72', 'shore', 'scale-0', 'scale-1']) {
    assert.equal(readAsset('assets/water/' + image + '.webp').toString('ascii', 8, 12), 'WEBP');
  }
});

test('an out-of-order decode cannot restore an earlier window or start an idle animation', async () => {
  let resolve;
  const waiting = new Promise(done => { resolve = done; });
  const page = gauge({decode: src => src.includes('level-68') ? waiting : Promise.resolve()});
  const old = page.update(68);
  await page.update(72);
  page.tick(100);
  assert.equal(page.canvas.hidden, false);
  assert.equal(page.jobs.size, 1);
  page.tick(600);
  resolve();
  await old;
  assert.equal(page.img.src, 'assets/water/level-72.webp');
  assert.equal(page.img.hidden, false);
  assert.equal(page.jobs.size, 0);
});

test('a failed reading while the water moves cancels the animation, including after recovery', async () => {
  const page = gauge();
  await page.update(68);
  page.tick(150);
  await page.update(68, true);
  assert.equal(page.ui['data-stale'], true);
  assert.equal(page.jobs.size, 0);
  await page.update(22, false, true);
  assert.equal(page.ui['data-stale'], false);
  assert.equal(page.img.hidden, false);
  assert.equal(page.canvas.hidden, true);
  assert.equal(page.jobs.size, 0);
});

test('reduced motion preserves distinct empty, nearly empty, nearly full and full readings', async () => {
  const page = gauge({reduced: true});
  for (const value of [0, 1, 99, 100]) await page.update(value);
  assert.equal(new Set(page.drawings.map(frame => frame.join('/'))).size, 4);
  assert.equal(page.jobs.size, 0);
});

test('a missing image or unavailable canvas never leaves a stale reading and a retry can succeed', async () => {
  let fail = true;
  const page = gauge({canvas: false, decode: () => fail ? Promise.reject() : Promise.resolve()});
  await page.update(55);
  assert.ok(page.img.hidden && page.canvas.hidden);
  fail = false;
  await page.update(55);
  assert.equal(page.img.src, 'assets/water/level-55.webp');
  assert.equal(page.img.hidden, false);
  assert.equal(page.jobs.size, 0);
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
