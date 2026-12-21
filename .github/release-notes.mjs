// Local formatter only. The changelog is the single source for both languages.
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

function requireFormat(ok, message) {
  if (!ok) throw new Error(message);
}

function numbered(section, last, prose) {
  const rows = section.trim().split('\n').filter(line => line.trim());
  const topics = rows.map((line, index) => {
    const match = /^(\d+)\. \*\*([^*]+)\*\* (.+)$/.exec(line);
    requireFormat(match && match[1] === String(index + 1) && match[2].trim() && match[3].trim(),
      'Each item needs a consecutive number, a bold topic and a verified change.');
    requireFormat(prose.test(match[3]), 'Check the language of item ' + match[1] + '.');
    return match[2];
  });
  requireFormat(topics.at(-1) === last && topics.indexOf(last) === topics.length - 1, 'Use one final item ' + last);
  return rows.length;
}

export function formatRelease(changelog) {
  const entry = changelog.replace(/\r\n/g, '\n').split(/^## /m)[1] ?? '';
  const version = entry.match(/^(?:\[Unreleased\] )?盏 · Fill (\d+\.\d+\.\d+)（Build \d+）/)?.[1];
  const markdown = entry.slice(entry.indexOf('\n') + 1).trim().replace(/^##(?=#)/gm, '') + '\n';
  requireFormat(!/\{\{|\}\}|<!--/.test(markdown), 'Remove template comments and placeholders before use.');
  const [matched, title, logo, en, zh, thanks, footer] =
    markdown.match(/^# (V[\d.]+ [A-Za-z]+)\n\n([^\n]+)\n\n## Changelog\n([\s\S]*?)\n## 更新日志\n([\s\S]*?)(?:\n## Thanks\n([\s\S]*?))?\n---\n([\s\S]+)$/) ?? [];
  requireFormat(matched && version && title.split(' ')[0] === 'V' + version, 'Check the version, single codename and section order.');
  requireFormat(/^<img src="https:\/\/raw\.githubusercontent\.com\/Runezyq\/fill\/main\/site\/assets\/app-icon\.png" [^<>]+>$/.test(logo), 'Use the Fill icon.');
  requireFormat(numbered(en, 'Other fixes and performance improvements', /[A-Za-z]{2}/) ===
    numbered(zh, '其他修复与性能优化', /\p{Script=Han}/u),
    'Match the English and Chinese lists item by item.');
  requireFormat(thanks === undefined || (thanks.trim() && !/^#/m.test(thanks.trim())), 'Omit Thanks without verified contributors.');
  const body = markdown.slice(markdown.indexOf('\n') + 1).trimStart();
  requireFormat(footer.trim() + '\n' === '**Fill is free. 盏可免费使用。**\n\n```sh\nbrew install --cask runezyq/tap/fill\n```\n',
    'Check the free Homebrew footer.');
  return { title, body, markdown };
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const option = process.argv[2] ?? '--markdown';
  requireFormat(['--title', '--body', '--markdown'].includes(option) && process.argv.length <= 3,
    'Use --title, --body or --markdown.');
  const input = readFileSync(new URL('../CHANGELOG.md', import.meta.url), 'utf8');
  const result = formatRelease(input);
  process.stdout.write(option === '--title' ? result.title + '\n' : option === '--body' ? result.body : result.markdown);
}
