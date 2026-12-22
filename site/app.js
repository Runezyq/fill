'use strict';

const $ = (selector, node = document) => node.querySelector(selector);
const $$ = (selector, node = document) => [...node.querySelectorAll(selector)];
const en = new URLSearchParams(location.search).get('lang') === 'en';
const tr = (zh, english) => en ? english : zh;
const put = (selector, value) => { $(selector).textContent = value; };
const reduce = matchMedia('(prefers-reduced-motion: reduce)');
const root = document.documentElement;
window.addEventListener('keydown', event => {
  if (!event.metaKey && !event.ctrlKey && !event.altKey) root.setAttribute('data-keys', '');
}, true);
window.addEventListener('pointerdown', () => root.removeAttribute('data-keys'), true);
const appearance = matchMedia('(prefers-color-scheme: dark)');

if (en) {
  document.documentElement.lang = 'en';
  document.title = 'Fill · Coding agents and quotas in the Mac menu bar';
  $('meta[name="description"]').content = 'Track Codex, Claude Code and Antigravity activity, usage, resets and API costs from the Mac menu bar.';
  $$('[data-en]').forEach(el => { el.textContent = el.dataset.en; });
  $$('[data-label]').forEach(el => el.setAttribute('aria-label', el.dataset.label));
  $$('[data-href-en]').forEach(el => { el.href = el.dataset.hrefEn; });
  Object.assign($('#language'), {textContent: '中', hreflang: 'zh-Hans', href: '?lang=zh'});
  $('#language').setAttribute('aria-label', '简体中文');
}
$('#language').addEventListener('click', event => {
  event.currentTarget.hash = location.hash;
});

function animate(node) {
  if (!root.hasAttribute('data-motion') || root.hasAttribute('data-keys') || !node.animate) return;
  node.getAnimations().filter(a => a.id === 'swap').forEach(a => a.cancel());
  node.animate([{opacity: .46, transform: 'translateY(3px)'}, {opacity: 1, transform: 'none'}],
               {duration: 180, easing: 'cubic-bezier(.19,.88,.23,1)', id: 'swap'});
}

function pressed(key, active) {
  $$('button[data-' + key + ']').forEach(btn => {
    btn.setAttribute('aria-pressed', String(btn.dataset[key] === String(active)));
  });
}

function positionSwitch(el) {
  const selected = $('[aria-pressed="true"]', el);
  if (!selected || !el.offsetWidth) return;
  const inset = parseFloat(getComputedStyle(el).paddingLeft);
  el.style.setProperty('--thumb-x', (selected.offsetLeft - inset) + 'px');
  el.style.setProperty('--thumb-width', selected.offsetWidth + 'px');
}

const themeKey = 'fill.theme';
let preferred;
try { preferred = localStorage.getItem(themeKey); } catch {}

function showCards(mode) {
  $('#gallery').dataset.mode = mode;
  pressed('mode', mode);
  positionSwitch($('.gallery .switch'));
  $$('[data-card]').forEach(img => {
    const kind = img.dataset.card;
    img.alt = kind === 'stats' ? tr('用量总览示例', 'Sample usage summary') : tr('每日用量示例', 'Sample daily usage');
    const actual = img.closest('.window') ? document.documentElement.dataset.theme : mode;
    img.src = 'assets/sample-' + kind + (en ? '-en' : '') + (actual === 'dark' ? '-dark' : '') + '.svg';
  });
  animate($('.samples'));
}

function setTheme(theme) {
  const dark = theme === 'dark';
  document.documentElement.dataset.theme = theme;
  $('#theme use').setAttribute('href', dark ? '#sun' : '#moon');
  $('#theme').setAttribute('aria-pressed', String(dark));
  $('meta[name="theme-color"]').content = dark ? '#171716' : '#f9f8f5';
  $('.nav .brand img').src = dark ? 'assets/mark-dark.svg' : 'assets/mark.svg';
  $$('.mac-brand img, .meter img, footer .brand img, .app-release img, #download>img').forEach(img => {
    img.src = dark ? 'assets/app-icon-dark.png' : 'assets/app-icon.png';
  });
  showCards(theme);
}
setTheme(preferred || (appearance.matches ? 'dark' : 'light'));
$('#theme').onclick = () => {
  preferred = document.documentElement.dataset.theme === 'dark' ? 'light' : 'dark';
  try { localStorage.setItem(themeKey, preferred); } catch {}
  setTheme(preferred);
};
appearance.addEventListener('change', event => {
  if (!preferred) setTheme(event.matches ? 'dark' : 'light');
});
$$('button[data-mode]').forEach(btn => { btn.onclick = () => showCards(btn.dataset.mode); });

const mast = $('.mast');
function updateHeader() {
  mast.classList.toggle('scrolled', scrollY > 16);
}
updateHeader();
window.addEventListener('scroll', updateHeader, {passive: true});

function toggleMenu(open) {
  $('#links').toggleAttribute('data-open', open);
  $('#mobile').setAttribute('aria-expanded', String(open));
  $('#mobile use').setAttribute('href', open ? '#close' : '#bars');
}
$('#mobile').onclick = () => toggleMenu(!$('#links').hasAttribute('data-open'));
document.addEventListener('click', e => {
  if (!e.target.closest('#mobile')) toggleMenu(false);
});
document.addEventListener('focusin', e => {
  if (!e.target.closest('.nav')) toggleMenu(false);
});
$$('a[data-open]').forEach(link => {
  link.onclick = e => {
    if (!$('#download').showModal || e.metaKey || e.ctrlKey || e.shiftKey) return;
    e.preventDefault();
    $('#download').showModal();
  };
});
$('[data-install]').onclick = () => $('#download').close();
$$('[data-zoom]').forEach(btn => {
  btn.onclick = () => {
    const img = $('img', btn);
    $('#full-image').src = img.src;
    $('#full-image').alt = img.alt;
    $('#lightbox').showModal();
  };
});
$$('dialog').forEach(dialog => {
  $('.dismiss', dialog).onclick = () => dialog.close();
  dialog.addEventListener('click', e => {
    if (e.target !== dialog) return;
    const r = dialog.getBoundingClientRect();
    if (e.clientX < r.left || e.clientX > r.right || e.clientY < r.top || e.clientY > r.bottom) dialog.close();
  });
});

let timer;
function toast(text) {
  clearTimeout(timer);
  put('#toast', text);
  timer = setTimeout(() => put('#toast', ''), 2400);
}
$('[data-copy]').onclick = async e => {
  const icon = $('use', e.currentTarget);
  try {
    await navigator.clipboard.writeText($('.brew code').textContent.trim());
    icon.setAttribute('href', '#check');
    toast(tr('已复制安装命令', 'Command copied'));
    setTimeout(() => icon.setAttribute('href', '#copy'), 1750);
  } catch {
    const range = document.createRange();
    range.selectNodeContents($('.brew code'));
    const selection = getSelection();
    selection.removeAllRanges();
    selection.addRange(range);
    toast(tr('已选中命令，请手动复制', 'Command selected. Copy it to continue.'));
  }
};

// The demo never reads activity, local files or account data.
const agents = {
  codex: {name: 'Codex', icon: 'codex', status: tr('正在修改文件', 'Editing files'), short: 72, week: 46,
    reset: tr('2 小时 08 分', '2h 08m'), tint: '#5087df'},
  claude: {name: 'Claude Code', icon: 'claude-code', status: tr('正在运行测试', 'Running tests'), short: 58, week: 81,
    reset: tr('47 分钟', '47m'), tint: '#e38c67'},
  agy: {name: 'Antigravity', icon: 'antigravity', status: tr('Gemini · 正在规划', 'Gemini · Planning'), short: 22, week: 68,
    reset: tr('1 小时 24 分', '1h 24m'), tint: '#30aba6'},
  deep: {name: 'DeepSeek Harness', icon: 'deepseek-harness', status: tr('正在读取项目', 'Reading project'),
    price: '$0.12', tokens: '96.0K', tint: '#636879'}
};
const codes = Object.keys(agents);
const appIcon = entry => 'assets/' + entry.icon + '.png';
let selected = 'codex';
let page = 'overview';
let range = 30;
let unit = 'tokens';
const pop = $('#popover');
const capsule = $('#capsule');
function panel(open) {
  capsule.setAttribute('aria-expanded', String(open));
  pop.hidden = !open;
  $('#panel-toggle').setAttribute('aria-expanded', String(open));
  put('#panel-toggle', open ? tr('收起面板', 'Hide panel') : tr('展开面板', 'Show panel'));
}
function agent(code, update = true) {
  selected = code;
  const a = agents[code];
  const api = Boolean(a.price);
  const sample = code === 'agy' ? [levels[0].value,levels[1].value] : [a.short, a.week];
  const failed = code === 'agy' && !$('#quota-error').hidden;
  pop.classList.toggle('api', api);
  $('#mini-icon').src = $('#pop-logo').src = appIcon(a);
  $('#pop-logo').classList.toggle('claude', code === 'claude');
  put('#agent-name', a.name);
  put('#mini-name', a.name.split(' ')[0]);
  put('#tray-label', a.name.split(' ')[0] + tr(' · 运行中', ' · Active'));
  put('#state', a.status);
  put('#label-5h', api ? tr('今日用量', 'Today') : tr('5 小时剩余', '5h left'));
  put('#label-7d', api ? tr('估算费用', 'Estimate') : tr('本周剩余', 'Week left'));
  put('#quota-5h', api ? a.tokens : sample[0] + '%');
  put('#quota-7d', api ? a.price : sample[1] + '%');
  put('#reset', failed ? tr('上次成功 · 6 分钟前', 'Last good read · 6m ago') : api ? tr('API 调用 · 模型单价估算', 'API · Estimated from prices') : tr('下次重置 · ', 'Next reset in ') + a.reset);
  if (!api) {
    $('#short-arc').style.strokeDasharray = sample[0] + ' 100';
    $('#long-arc').style.strokeDasharray = sample[1] + ' 100';
  }
  panel(true);
  pressed('agent', code);
  $('.keys').style.setProperty('--slot', $$('.key').findIndex(el => el.dataset.agent === code));
  $('.capsule-icon').dataset.agent = code;
  if (update) {
    animate($('.pop-head'));
    animate($('.pop-data'));
  }
}
capsule.onclick = $('#panel-toggle').onclick = () => panel(pop.hidden);
$('.window').addEventListener('pointerdown', () => {
  if (mobileView.matches && !pop.hidden) panel(false);
});
$('.window').addEventListener('focusin', () => {
  if (mobileView.matches && !pop.hidden) panel(false);
});
document.addEventListener('keydown', event => {
  if (event.key !== 'Escape' || $('dialog[open]')) return;
  if ($('#links').hasAttribute('data-open')) {
    toggleMenu(false);
    $('#mobile').focus();
  } else if (!pop.hidden && ($('#demo').contains(document.activeElement) || $('.keys').contains(document.activeElement))) {
    panel(false);
    capsule.focus({preventScroll: true});
  }
});
$('#tour').onclick = () => agent(codes[(codes.indexOf(selected) + 1) % codes.length]);
$$('a[href="#demo"]').forEach(link => link.addEventListener('click', () => {
  agent(selected, false);
  animate(pop);
}));
$$('[data-agent]').forEach(btn => {
  const id = btn.dataset.agent;
  btn.title = agents[id].name;
  btn.onclick = () => {
    agent(id);
    if (btn.closest('.keys')) {
      const bounds = pop.getBoundingClientRect();
      if (!$('#studio').open && (bounds.top < $('.mast').offsetHeight || bounds.bottom > innerHeight - 8)) {
        $('#demo').scrollIntoView({block:'start'});
      }
    }
  };
});
// Four independent sample windows. Moving a surface changes only that window.
// With JS off, the original, labelled meters are still readable.
const lab = $('.water-lab');
const levels = $$('.quota-rows meter');
const level = $('#level');
let selectedWindow = 0;
const showWater = createWaterGauge($('.gauge'), reduce);
const windows = $('.readings');
for (const button of $$('button', windows)) {
  button.onclick = () => {
    const index = selectedWindow - selectedWindow % 2 + Number(button.dataset.window);
    if (index === selectedWindow) return;
    selectedWindow = index;
    renderLevel();
  };
}
const windowTitle = index => levels[index].getAttribute('aria-label')
  .replace(' 5h', tr(' · 5 小时', ' · 5 hours'))
  .replace(' 7d', tr(' · 本周', ' · Week'));

// One dot per percentage point. The meter is still the value source and the
// no-script fallback. Two paths per chart keep dragging independent of dot count.
const dotPositions = Array.from({length: 100}, (_, i) =>
  'M' + (3 + i % 20 * 6) + ' ' + (27 - Math.floor(i / 20) * 6) + 'h.01');
function quotaMatrix(meter) {
  const svg = name => document.createElementNS('http://www.w3.org/2000/svg', name);
  const chart = svg('svg');
  const track = svg('path');
  const fill = svg('path');
  chart.setAttribute('viewBox', '0 0 120 30');
  chart.setAttribute('class', 'matrix');
  chart.setAttribute('aria-hidden', 'true');
  track.setAttribute('d', dotPositions.join(''));
  chart.append(track, fill);
  meter.after(chart);
  meter.hidden = true;
  let previous;
  return () => {
    if (meter.value !== previous) {
      fill.setAttribute('d', dotPositions.slice(0, meter.value).join(''));
      previous = meter.value;
    }
  };
}
const matrices = levels.map(quotaMatrix);

function renderLevel(stale = !$('#quota-error').hidden) {
  const meter = levels[selectedWindow];
  const n = meter.value;
  const name = windowTitle(selectedWindow);
  const group = $('b', meter.closest('.quota-row')).textContent;
  pressed('window', selectedWindow % 2);
  positionSwitch(windows);
  put('#gauge-name', name);
  put('#volume', stale ? '—' : n + '%');
  put('#remaining', stale ? tr('读取失败', 'Unavailable') : tr('剩余', 'left'));
  put('#water-caption', stale ? tr('查看上次读数','Last reading') : group + tr(' · 示例',' · Sample'));
  showWater(n, stale);
  level.value = n;
  level.disabled = stale;
  level.style.setProperty('--percent', n + '%');
  level.setAttribute('aria-valuetext', (stale ? tr('上次 ', 'Last ') : '') + n + tr('% 剩余', '% left'));
  put('#pool-name', name);
  put('#level-value', (stale ? tr('上次 ', 'Last ') : '') + n + '%');
  lab.classList.toggle('missing-data', stale);
  put('#level-help', stale ? tr('读取失败 · 水位暂不可用', 'Read failed · level unavailable')
                          : tr('示例 · 每个点代表 1%', 'Sample · Each dot is 1%'));
  // The interior occupies y=30...64, with no ink at 0% and a flat rim at 100%.
  const wave = Math.min(4, .34 * n, .34 * (100 - n));
  const y = 64 - .34 * n;
  $('.surface', lab).setAttribute('d', 'M20 ' + y + 'C39 ' + (y - wave * 2) +
    ' 61 ' + (y + wave * 2) + ' 80 ' + y + 'V66H20Z');
  agents.agy.short = levels[0].value;
  agents.agy.week = levels[1].value;
  if (selected === 'agy') agent('agy', false);
  if (page === 'activity') drawRows('activity');
  levels.forEach((it, i) => {
    matrices[i]();
    const target = $('.pick-window', it.parentNode);
    target.setAttribute('aria-pressed', String(i === selectedWindow));
    target.setAttribute('aria-label', windowTitle(i) + ' · ' + it.value + '%' + (stale ? tr('，上次读数', ', last known') : ''));
  });
}

levels.forEach((meter, index) => {
  const area = meter.parentNode;
  const btn = document.createElement('button');
  btn.className = 'pick-window';
  btn.type = 'button';
  btn.setAttribute('aria-controls', 'level');
  btn.onclick = () => {
    selectedWindow = index;
    renderLevel();
  };
  area.append(btn);
});
level.oninput = () => {
  if (level.disabled) return;
  const meter = levels[selectedWindow];
  meter.value = level.valueAsNumber;
  $('strong', meter.parentNode).textContent = level.value + '%';
  renderLevel();
};
lab.hidden = false;
renderLevel();

$('#fault').onclick = () => {
  const stale = $('.quota-lab').classList.toggle('stale');
  $('#quota-error').hidden = !stale;
  renderLevel(stale);
  $('#fault').setAttribute('aria-pressed', String(stale));
  put('#fault span', stale ? tr('恢复读取', 'Retry') : tr('模拟读取失败', 'Simulate a read error'));
  put('#freshness', stale ? tr('上次成功 · 6 分钟前', 'Last good read · 6m ago') : tr('示例 · 刚刚更新', 'Demo · Updated just now'));
};

// All ranges are slices of the same synthetic history. Estimates reflect the
// mix of models used each day, so cost and token share can rank differently.
const series = Array.from({length: 90}, (_, i) => {
  const base = i < 60 ? [225, 360, 482, 127] : i < 83 ? [610, 340, 270, 124] : [401, 710, 258, 134];
  const amounts = i === 89 ? [541, 504, 282, 96] : base.map((v, j) =>
    Math.round(v * (.34 + .44 * (1 + Math.sin(i * 2.13 + j))) * (.64 + .34 * (1 + Math.cos(i * .34 - j)))));
  const tokens = amounts.map(v => v * 1000);
  const cost = amounts.map((v, j) => v * [.0035, .0083, .0048, .00125][j]);
  return {tokens, cost};
});
const sum = values => values.reduce((a, b) => a + b, 0);
function format(n, metric = unit) {
  if (metric === 'cost') return '$' + n.toFixed(2);
  return n >= 1000000 ? (n / 1000000).toFixed(1) + 'M' : (n / 1000).toFixed(1) + 'K';
}
function drawOrbit(totals) {
  const rank = totals.map((v, i) => i).sort((a, b) => totals[b] - totals[a]);
  const positions = [[36, 34], [79, 42], [52, 78], [15, 75]];
  $$('.orb').forEach((node, i) => {
    const index = rank.indexOf(i);
    const [x, y] = positions[index];
    const size = 11 + 33 * Math.sqrt(totals[i] / totals[rank[0]]);
    const d = Math.min(size, [44, 37, 30, 23][index]);
    const scale = 1 - (range === 7 ? .045 : range === 90 ? .025 : 0);
    node.style.setProperty('--x', x + '%');
    node.style.setProperty('--y', y + '%');
    node.style.setProperty('--d', (d * scale) + '%');
    node.classList.toggle('compact', d < 32);
    node.classList.toggle('tiny', d < 21);
    const value = format(totals[i]);
    $('b', node).textContent = value;
    node.title = agents[codes[i]].name + ' · ' + value;
    node.setAttribute('aria-label', node.title);
  });
}

function drawUsage() {
  const slice = series.slice(-range).map(day => day[unit]);
  const daily = slice.map(sum);
  const total = sum(daily);
  const totals = codes.map((_, i) => sum(slice.map(d => d[i])));
  const metric = unit === 'cost' ? tr('API 等值', 'API value') : tr('Token 用量', 'tokens');
  put('#period-label', tr('近 ' + range + ' 天 ' + metric, range + '-day ' + metric));
  put('#total', format(total));
  put('#today', format(daily.at(-1)));
  put('#avg', format(total / range));
  put('#bar-label', tr('每日 ' + metric, 'Daily ' + metric));
  put('#from', tr(range - 1 + ' 天前', range - 1 + ' days ago'));
  pressed('unit', unit);
  pressed('period', range);
  $$('.small').forEach(positionSwitch);
  drawOrbit(totals);
  let accrued = 0;
  const points = daily.map((amount, i) => {
    accrued += amount;
    return 'L' + (i + 1) * 260 / range + ',' + (72 - 68 * accrued / total);
  }).join('');
  $('#line').setAttribute('d', 'M0,72' + points);
  $('#area').setAttribute('d', 'M0,72' + points + 'V75H0Z');
  $('#tip').setAttribute('cx', '260');
  $('#tip').setAttribute('cy', '4');
  const chart = $('#chart');
  chart.style.gap = (range === 90 ? .15 : range === 30 ? .52 : 1) + 'em';
  const high = Math.max(...daily);
  chart.replaceChildren(...daily.map((amount, i) => {
    const bar = document.createElement('i');
    const largest = slice[i].indexOf(Math.max(...slice[i]));
    bar.style.height = amount / high * 100 + '%';
    bar.style.backgroundColor = agents[codes[largest]].tint;
    bar.style.animationDelay = (i / range) * 130 + 'ms';
    const ago = daily.length - i - 1;
    const day = ago ? tr(ago + ' 天前', ago + 'd ago') : tr('今天', 'Today');
    bar.title = day + ' · ' + format(amount);
    return bar;
  }));
  chart.setAttribute('role', 'img');
  chart.setAttribute('aria-label', tr('每日峰值 ', 'Daily peak ') + format(high) + ' · ' + metric);
  animate($('#trend'));
  animate($('#total'));
}

function drawRows(id) {
  const live = id === 'activity';
  const rows = document.createElement('div');
  rows.className = 'rows';
  for (const [i, code] of codes.entries()) {
    const item = agents[code];
    const row = document.createElement('div');
    row.className = 'demo-row';
    const title = document.createElement('button');
    title.className = 'row-id ' + code;
    title.onclick = () => agent(code);
    const img = new Image();
    img.src = appIcon(item);
    img.alt = '';
    const day = series.at(-1);
    const info = document.createElement('span');
    info.textContent = live ? item.status : format(day.tokens[i], 'tokens');
    const value = document.createElement('b');
    value.textContent = live ? (item.short != null ? item.short + '%' : 'API') : format(day.cost[i], 'cost');
    title.append(img, item.name);
    row.append(title, info, value);
    rows.append(row);
  }
  const note = document.createElement('p');
  note.className = 'pane-note';
  note.textContent = live ? tr('显示 5 小时剩余量 · 选择助手查看详情', '5-hour balance · Select an agent for details') :
    tr('今日 Token 和 API 等值 · 示例价格', 'Tokens and API value today · Sample prices');
  $('#' + id).replaceChildren(rows, note);
}

function setPage(id) {
  if (id === page) return;
  page = id;
  pressed('page', id);
  put('#wtitle', $('[data-page="' + id + '"] span').textContent);
  $('#period').hidden = id !== 'overview';
  $$('.pane').forEach(el => { el.hidden = el.id !== id; });
  if (id === 'activity') drawRows(id);
  if (id === 'overview') $$('.small').forEach(positionSwitch);
  animate($('#' + id));
}
$$('[data-page]').forEach(btn => { btn.onclick = () => setPage(btn.dataset.page); });
$$('[data-period]').forEach(btn => {
  btn.onclick = () => {
    const next = Number(btn.dataset.period);
    if (range === next) return;
    range = next;
    drawUsage();
  };
});
$$('[data-unit]').forEach(btn => {
  btn.onclick = () => {
    if (unit === btn.dataset.unit) return;
    unit = btn.dataset.unit;
    drawUsage();
  };
});
agent(selected, false);
drawUsage();
drawRows('activity');
drawRows('ledger');

const mobileView = matchMedia('(max-width:740px)');
function layout() {
  if (mobileView.matches) setPage('overview');
  else toggleMenu(false);
  $$('.switch').forEach(positionSwitch);
}
layout();
document.fonts.ready.then(layout);
window.addEventListener('resize', layout, {passive:true});

// Keep counts and prices in this page only.
const fields = $$('.bill-grid input');
const hint = $('#price-hint').textContent;
function recalculate() {
  const {invalid, label, shares} = estimateCost(fields.map(field => field.value));
  fields.forEach((field, i) => field.setAttribute('aria-invalid', String(invalid[i])));
  put('#result', label);
  $('#result').classList.toggle('long', label.length > 11);
  $$('.bill-bar i').forEach((part, i) => { part.style.width = shares[i] + '%'; });
  put('#price-hint', invalid.some(Boolean) ?
    tr('用量最多 12 位整数，单价最多 6 位整数、6 位小数，均须非负。',
       'Use up to 12 digits for counts. Rates allow six digits before and after the decimal. No negatives.') : hint);
}
fields.forEach(field => {
  field.setAttribute('aria-describedby', 'price-hint');
  field.addEventListener('input', recalculate);
});
$('#defaults').onclick = () => {
  fields.forEach(field => { field.value = field.defaultValue; });
  recalculate();
};
recalculate();

// The floating lens uses the measured label width so English and Chinese share the same layout.
const links = $('#links');
const sections = $$('a', links).map(a => [a, $(a.hash)]);
let activeLink;
let hoverLink;
function highlight(link) {
  links.toggleAttribute('data-highlight', Boolean(link));
  if (!link) return;
  links.style.setProperty('--lens-x', link.offsetLeft + 'px');
  links.style.setProperty('--lens-w', link.offsetWidth + 'px');
}
function followSection() {
  const at = Math.min(innerHeight * .37, 310);
  const section = sections.find(([,block]) => {
    const rect = block.getBoundingClientRect();
    return rect.top <= at && rect.bottom > at;
  });
  const next = section?.[0];
  if (next !== activeLink) {
    activeLink?.removeAttribute('aria-current');
    activeLink = next;
    activeLink?.setAttribute('aria-current','location');
  }
  highlight(hoverLink || activeLink);
}
links.addEventListener('pointerover', event => {
  if (event.pointerType !== 'mouse') return;
  hoverLink = event.target.closest('a');
  highlight(hoverLink || activeLink);
});
links.addEventListener('pointerleave', () => {
  hoverLink = null;
  highlight(activeLink);
});
links.addEventListener('focusin', e => highlight(e.target.closest('a')));
links.addEventListener('focusout', () => highlight(hoverLink || activeLink));
new ResizeObserver(followSection).observe(links);
const observer = new IntersectionObserver(followSection,{threshold:[0,.1,.5,.9,1]});
sections.forEach(([,node]) => observer.observe(node));
let pending = 0;
window.addEventListener('scroll', () => {
  if (!pending) pending = requestAnimationFrame(() => { pending = 0; followSection(); });
}, {passive:true});
followSection();

for (const surface of $$('.nav, .keys, .popover')) {
  surface.addEventListener('pointermove', e => {
    if (reduce.matches || e.pointerType !== 'mouse') return;
    surface.style.setProperty('--light-x', (e.clientX - surface.getBoundingClientRect().left) + 'px');
  },{passive:true});
  surface.addEventListener('pointerleave', () => surface.style.removeProperty('--light-x'));
}

// Move the original live view; do not fork application state or duplicate IDs.
$('.coverage-link').addEventListener('click', event => {
  if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
  $('#coverage').open = true;
});
const studio = $('#studio');
const expandDemo = $('#expand-demo');
const demo = $('#demo');
const demoParent = demo.parentElement;
let studioOrigin;
function openStudio() {
  if (studio.open) return;
  studioOrigin = document.activeElement;
  demoParent.style.minHeight = demoParent.offsetHeight + 'px';
  $('.stage',studio).append(demo);
  studio.showModal();
  layout();
}
function closeStudio() {
  demoParent.append(demo);
  demoParent.style.minHeight = '';
  layout();
  (studioOrigin || expandDemo).focus({preventScroll:true});
}
expandDemo.onclick = openStudio;
studio.addEventListener('close', closeStudio);
$('.cta [href="#demo"]').addEventListener('click', event => {
  if (event.metaKey || event.ctrlKey || event.shiftKey || !studio.showModal) return;
  event.preventDefault();
  if (!studio.open) openStudio();
});
if (!studio.showModal) expandDemo.hidden = true;

// Wait for styles to settle. An inactive web view must also render a complete snapshot.
function syncMotion() {
  if (document.hidden || reduce.matches) {
    document.documentElement.removeAttribute('data-motion');
    return;
  }
  requestAnimationFrame(() => requestAnimationFrame(() => {
    if (!document.hidden && !reduce.matches) document.documentElement.setAttribute('data-motion','');
  }));
}
document.addEventListener('visibilitychange', syncMotion);
reduce.addEventListener('change',syncMotion);
syncMotion();
