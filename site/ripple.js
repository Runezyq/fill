'use strict';

(() => {
  const watch = $('#watch');
  const film = $('#film');
  const player = $('video',film);
  const photo = $('#photo');
  const shot = $('#shot');
  const tabs = $('.scenes');
  const labels = {
    month: tr('这 30 天的示例中，Antigravity 用掉的 Token 最多。','Antigravity used the most tokens in this 30-day sample.'),
    price: tr('换算成 API 等值，估算费用最高的是 Claude Code。','Claude Code had the highest estimated API cost in the same period.'),
    share: tr('把总量和每日用量排在一起，发布前先预览。','Preview totals and daily usage side by side before publishing.'),
    dark: tr('深色外观下的 30 天用量。','The same 30 days of activity in dark mode.')
  };

  // Set the initial language synchronously. Later changes keep the previous
  // picture on screen until the requested screenshot has decoded.
  let revision = 0;
  async function choose(key) {
    const id = ++revision;
    pressed('scene',key);
    positionSwitch(tabs);
    const next = id === 1 ? shot : new Image();
    const src = 'assets/film/' + key + (en ? '-en' : '-zh') + '.webp';
    if (next.getAttribute('src') !== src) next.src = src;
    try {
      await next.decode();
    } catch {
      if (id !== revision) return;
      pressed('scene',shot.dataset.sceneName || 'month');
      positionSwitch(tabs);
      toast(tr('截图加载失败，请重试。','Couldn’t load this screenshot. Try again.'));
      return;
    }
    if (id !== revision) return;
    if (shot.src !== next.src) {
      if (!reduce.matches) animate(shot);
      shot.src = next.src;
    }
    shot.dataset.sceneName = key;
    shot.alt = labels[key];
    put('#shot-caption',labels[key]);
  }
  for (const button of $$('button',tabs)) button.onclick = () => choose(button.dataset.scene);
  choose('month');
  $('#open-shot').onclick = () => {
    if (!photo.showModal) { location.assign(shot.src); return; }
    const large = $('img',photo);
    large.src = shot.src;
    large.alt = shot.alt;
    photo.showModal();
  };

  // No autoplay, external player or media request on an ordinary page visit.
  function openFilm(play) {
    if (film.open || !film.showModal) return;
    const url = $('.film-link',film).href;
    if (!player.src) {
      player.poster = en ? 'assets/cover-en.png' : 'assets/cover.png';
      player.src = url;
    }
    film.showModal();
    if (play) player.play().catch(() => { if (film.open) player.focus(); });
  }
  watch.onclick = event => {
    if (event.ctrlKey || event.shiftKey || event.metaKey || event.altKey) return;
    if (!film.showModal) return;
    event.preventDefault();
    openFilm(true);
  };
  if (!film.showModal) watch.href = $('.film-link',film).href;
  film.addEventListener('close', () => {
    player.pause();
    if (player.ended) player.currentTime = 0;
    clearHash('#film');
  });
  function clearHash(hash) {
    if (location.hash === hash) {
      try { history.replaceState(null,'',location.pathname + location.search); } catch {}
    }
  }
  function deepLink() {
    if ($('dialog[open]')) return;
    if (location.hash === '#film') openFilm(false);
    if (location.hash === '#demo' && studio.showModal) openStudio();
  }
  studio.addEventListener('close', () => clearHash('#demo'));
  addEventListener('hashchange',deepLink);
  deepLink();

  // Only the activated icon moves.
  for (const target of $$('#links a, .scenes button, .readings button, .sidepages button, .keys button')) {
    target.addEventListener('click', () => {
      if (reduce.matches || root.hasAttribute('data-keys') || document.hidden) return;
      const item = $('.i', target) || $('img', target);
      if (!item?.animate) return;
      item.getAnimations().filter(a => a.id === 'tap').forEach(a => a.cancel());
      item.animate([
        {transform:'scale(.83)', offset:0},
        {transform:'scale(1.13)', offset:.37},
        {transform:'scale(1)', offset:1}
      ], {duration:185, easing:'ease-out', id:'tap'});
    });
  }

  // The 36 poses share a single sheet, fetched only on interaction.
  const drop = $('.drop');
  const canvas = $('canvas',drop);
  const glass = $('img',drop);
  const ctx = canvas.getContext('2d');
  let sheet;
  let pending = false;
  let tick = 0;
  function restore() {
    cancelAnimationFrame(tick);
    drop.removeAttribute('data-playing');
    canvas.hidden = true;
    glass.style.visibility = '';
    pending = false;
  }
  async function ripple() {
    if (pending || !ctx || reduce.matches || root.hasAttribute('data-keys')) return;
    pending = true;
    if (!sheet) {
      sheet = new Image();
      sheet.src = 'assets/film/drop.webp';
    }
    try { await sheet.decode(); } catch { sheet = null; restore(); return; }
    if (document.hidden || reduce.matches) { restore(); return; }
    const start = performance.now();
    canvas.hidden = false;
    glass.style.visibility = 'hidden';
    drop.setAttribute('data-playing','');
    function step(now) {
      const n = Math.min(35,Math.floor((now - start) * .015));
      ctx.clearRect(0,0,548,548);
      ctx.drawImage(sheet,n % 6 * 548,Math.floor(n / 6) * 548,548,548,0,0,548,548);
      if (now - start >= 2750) restore();
      else tick = requestAnimationFrame(step);
    }
    step(start);
  }
  drop.addEventListener('pointerenter',e => { if (e.pointerType === 'mouse') ripple(); });
  drop.addEventListener('click',ripple);
  function motionPreference() {
    drop.disabled = reduce.matches;
    if (reduce.matches) restore();
  }
  motionPreference();
  reduce.addEventListener('change',motionPreference);
})();
