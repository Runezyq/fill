(() => {
  const doc = document;
  const root = doc.documentElement;
  const params = new URLSearchParams(location.search);
  const assetVersion = '1.0.4';
  const reducedMotion = matchMedia('(prefers-reduced-motion: reduce)').matches;
  let lang = params.get('lang') === 'en' ? 'en' : 'zh';
  let currentScene = 'overview';
  let faultMode = false;
  let cardTheme = 'light';
  let rhythmMode = 'full';

  const scenes = {
    overview: { zh: '满盏有数，静候回流。', en: 'Measured to the rim, quiet till reset.' },
    activity: { zh: '炉火记下每一程。', en: 'Every live turn in sight.' },
    accounts: { zh: '诸窑釉色分明。', en: 'Each account in its glaze.' },
    share:    { zh: '开片也可赠人。', en: 'Shareable in fine crackle.' },
    price:    { zh: '一笔一笔入谱。', en: 'Every charge on the scroll.' },
    dark:     { zh: '曜石静夜。',     en: 'Calm obsidian dark.' }
  };

  // Meaningful real product states inside the kinetic art stage
  const rhythmStates = {
    full: {
      hudZh: '盏 · 92% · 5h 充裕',
      hudEn: 'Fill · 92% · 5h full',
      titleZh: '双窗余量，抬眼即明',
      titleEn: 'Quotas held in your menu bar.'
    },
    spark: {
      hudZh: 'Codex · 跑测试中 · 1m 24s',
      hudEn: 'Codex · Running checks · 1m 24s',
      titleZh: '哪路在跑、何时待批，一触即回',
      titleEn: 'Live turns & approval waits, one click away.'
    },
    return: {
      hudZh: '0% → 1月1日 07:24 · 已入 Things 3',
      hudEn: '0% → Jan 1 07:24 · Synced to Things 3',
      titleZh: '重置时间自动写入 Things 3 与提醒事项',
      titleEn: 'Resets synced to Things 3 & Reminders.'
    }
  };

  const sampleQuotas = [
    { name: 'Antigravity · Gemini (5h)', pct: 48, metaZh: '22:54 回流', metaEn: 'Resets 22:54' },
    { name: 'Antigravity · Claude / GPT (7d)', pct: 12, metaZh: '1月1日 07:24 · Things 3', metaEn: 'Jan 1 07:24 · Things 3' },
    { name: 'Codex · 7d', pct: 64, metaZh: '12月27日 09:44', metaEn: 'Dec 27 09:44' }
  ];

  const tr = (zh, en) => (lang === 'en' ? en : zh);
  const isDarkNow = () => root.getAttribute('data-theme') === 'dark'
    || (!root.getAttribute('data-theme') && matchMedia('(prefers-color-scheme: dark)').matches);

  // Reusable Draggable Liquid Glass Selection Rail (mirrors Mac GlassSelectionRail physics!)
  const glassRails = [];
  function initGlassRail(railEl, onSelect) {
    const lens = railEl.querySelector('.glass-lens');
    const buttons = [...railEl.querySelectorAll('button')];
    if (!lens || !buttons.length) return null;

    let dragging = false;
    let pointerId = null;
    let startX = 0;
    let activeIdx = Math.max(0, buttons.findIndex(b => b.getAttribute('aria-pressed') === 'true'));
    let moved = false;

    function layoutAt(fractionalIdx, lift = false) {
      const n = buttons.length;
      const clamped = Math.max(0, Math.min(n - 1, fractionalIdx));
      const railRect = railEl.getBoundingClientRect();
      if (!railRect.width) return;
      const pad = 3;
      const innerW = railRect.width - pad * 2;
      const segW = innerW / n;
      const x = clamped * segW;
      lens.style.width = `${segW.toFixed(2)}px`;
      lens.style.transform = `translate3d(${x.toFixed(2)}px, 0, 0)${lift ? ' scale(1.022)' : ''}`;
    }

    function selectIndex(idx, trigger = true) {
      const next = Math.max(0, Math.min(buttons.length - 1, idx));
      const changed = next !== activeIdx;
      activeIdx = next;
      buttons.forEach((b, i) => b.setAttribute('aria-pressed', i === activeIdx ? 'true' : 'false'));
      layoutAt(activeIdx, false);
      if (trigger && changed) onSelect(buttons[activeIdx], activeIdx);
    }

    function idxFromClientX(clientX) {
      const rect = railEl.getBoundingClientRect();
      const pad = 3;
      const innerW = Math.max(1, rect.width - pad * 2);
      const segW = innerW / buttons.length;
      const rel = (clientX - rect.left - pad) / segW - 0.5;
      return Math.max(0, Math.min(buttons.length - 1, rel));
    }

    railEl.addEventListener('pointerdown', e => {
      if (e.button !== 0) return;
      dragging = true;
      moved = false;
      pointerId = e.pointerId;
      startX = e.clientX;
      railEl.setPointerCapture(pointerId);
      railEl.classList.add('is-dragging');
      const f = idxFromClientX(e.clientX);
      layoutAt(f, true);
    });

    railEl.addEventListener('pointermove', e => {
      if (!dragging || e.pointerId !== pointerId) return;
      if (Math.abs(e.clientX - startX) > 4) moved = true;
      const f = idxFromClientX(e.clientX);
      layoutAt(f, true);
      const nearest = Math.round(f);
      if (nearest !== activeIdx) {
        activeIdx = nearest;
        buttons.forEach((b, i) => b.setAttribute('aria-pressed', i === activeIdx ? 'true' : 'false'));
        onSelect(buttons[activeIdx], activeIdx);
      }
    });

    function endDrag(e) {
      if (!dragging || e.pointerId !== pointerId) return;
      dragging = false;
      railEl.classList.remove('is-dragging');
      try { railEl.releasePointerCapture(pointerId); } catch {}
      const nearest = Math.round(idxFromClientX(e.clientX));
      selectIndex(nearest, true);
    }

    railEl.addEventListener('pointerup', endDrag);
    railEl.addEventListener('pointercancel', endDrag);

    // Keyboard & programmatic clicks
    buttons.forEach((btn, idx) => {
      btn.addEventListener('click', () => {
        if (moved) { moved = false; return; }
        selectIndex(idx, true);
      });
    });

    const controller = {
      sync: () => {
        const i = buttons.findIndex(b => b.getAttribute('aria-pressed') === 'true');
        if (i >= 0) activeIdx = i;
        layoutAt(activeIdx, false);
      }
    };
    glassRails.push(controller);
    requestAnimationFrame(() => controller.sync());
    return controller;
  }

  function syncAllRails() { glassRails.forEach(r => r.sync()); }
  window.addEventListener('resize', syncAllRails);

  function drawFillMarkPath(ctx, size) {
    const s = size / 100;
    ctx.save();
    ctx.translate(-size / 2, -size / 2);
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';

    ctx.beginPath();
    ctx.moveTo(16 * s, 44 * s);
    ctx.bezierCurveTo(16 * s, 65 * s, 31 * s, 78 * s, 50 * s, 78 * s);
    ctx.bezierCurveTo(69 * s, 78 * s, 84 * s, 65 * s, 84 * s, 44 * s);
    ctx.lineWidth = Math.max(1.2, 10.5 * s);
    ctx.stroke();

    ctx.beginPath();
    ctx.moveTo(34 * s, 91 * s);
    ctx.lineTo(66 * s, 91 * s);
    ctx.lineWidth = Math.max(1.1, 8.5 * s);
    ctx.stroke();

    ctx.beginPath();
    ctx.moveTo(50 * s, 12 * s);
    ctx.bezierCurveTo(42 * s, 22 * s, 38 * s, 28 * s, 38 * s, 33 * s);
    ctx.bezierCurveTo(38 * s, 40 * s, 43.4 * s, 45 * s, 50 * s, 45 * s);
    ctx.bezierCurveTo(56.6 * s, 45 * s, 62 * s, 40 * s, 62 * s, 33 * s);
    ctx.bezierCurveTo(62 * s, 28 * s, 58 * s, 22 * s, 50 * s, 12 * s);
    ctx.closePath();
    ctx.fill();
    ctx.restore();
  }

  function initRadiantCanvas(canvasId, opts) {
    const canvas = doc.getElementById(canvasId);
    if (!canvas) return null;
    const ctx = canvas.getContext('2d');
    if (!ctx) return null;

    let w = 0, h = 0, dpr = 1;
    let pointerX = 0.5, pointerY = 0.5;
    let running = true;

    const particles = Array.from({ length: opts.count }, (_, i) => {
      const goldenAngle = i * 2.399963229728653;
      const layer = i % 3;
      return {
        angle: goldenAngle + (Math.random() - 0.5) * 0.14,
        progress: (i / opts.count + Math.random() * 0.08) % 1,
        speed: opts.baseSpeed * (0.72 + (i % 5) * 0.14),
        baseSize: opts.minSize + (layer * 0.38 + Math.random() * 0.4) * (opts.maxSize - opts.minSize),
        toneIdx: i % 4,
        spin: (Math.random() - 0.5) * 0.32
      };
    });

    function resize() {
      const rect = canvas.getBoundingClientRect();
      if (!rect.width || !rect.height) return;
      dpr = Math.min(window.devicePixelRatio || 1, 2);
      w = rect.width;
      h = rect.height;
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
      if (reducedMotion) renderFrame(0);
    }

    const palette = () => isDarkNow()
      ? ['#faf9f5', '#9cc2d9', '#e07b58', '#8d9b8f']
      : ['#141413', '#1d3a4c', '#c7623f', '#6b7b6e'];

    let lastTime = performance.now();
    let ringPhase = 0;

    function renderFrame(dt) {
      if (!w || !h) return;
      ctx.clearRect(0, 0, w, h);

      const cx = w * 0.5 + (pointerX - 0.5) * opts.parallax;
      const cy = h * 0.5 + (pointerY - 0.5) * opts.parallax * 0.6;
      const maxR = Math.hypot(w * 0.56, h * 0.62);
      const colors = palette();

      const modeMult = opts.interactive
        ? (rhythmMode === 'spark' ? 1.85 : rhythmMode === 'return' ? -0.95 : 1.0)
        : 1.0;

      ringPhase = (ringPhase + dt * 0.14 * Math.abs(modeMult)) % 1;
      ctx.save();
      const rayCount = opts.interactive ? 24 : 16;
      ctx.strokeStyle = isDarkNow() ? 'rgba(250,249,245,0.055)' : 'rgba(20,20,19,0.042)';
      ctx.lineWidth = 1;
      for (let r = 0; r < rayCount; r++) {
        const a = (r / rayCount) * Math.PI * 2 + ringPhase * 0.12;
        ctx.beginPath();
        ctx.moveTo(cx + Math.cos(a) * 34, cy + Math.sin(a) * 34);
        ctx.lineTo(cx + Math.cos(a) * maxR, cy + Math.sin(a) * maxR);
        ctx.stroke();
      }
      for (let k = 0; k < 4; k++) {
        let p = (ringPhase + k * 0.25) % 1;
        if (opts.interactive && rhythmMode === 'return') p = 1 - p;
        const rad = 28 + p * maxR * 0.92;
        const alpha = Math.sin(p * Math.PI) * (opts.interactive ? 0.15 : 0.08);
        ctx.strokeStyle = isDarkNow()
          ? `rgba(156,194,217,${alpha.toFixed(3)})`
          : `rgba(29,58,76,${alpha.toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(cx, cy, rad, 0, Math.PI * 2);
        ctx.stroke();
      }
      ctx.restore();

      for (const p of particles) {
        p.progress += dt * p.speed * modeMult;
        if (p.progress >= 1) p.progress -= 1;
        if (p.progress < 0) p.progress += 1;

        const eased = Math.pow(p.progress, 1.32);
        const dist = 24 + eased * maxR;
        const x = cx + Math.cos(p.angle) * dist;
        const y = cy + Math.sin(p.angle) * dist;

        const edgeFade = Math.sin(Math.min(1, p.progress) * Math.PI);
        const alpha = edgeFade * opts.maxAlpha * (opts.interactive && rhythmMode === 'spark' ? 1.15 : 1.0);
        if (alpha < 0.01) continue;

        const scale = 0.42 + eased * 1.18;
        const size = p.baseSize * scale;
        const color = colors[p.toneIdx];

        if (opts.trails && dist > 60) {
          const tailLen = size * (opts.interactive && rhythmMode === 'spark' ? 1.9 : 1.1);
          const tx = cx + Math.cos(p.angle) * Math.max(20, dist - tailLen);
          const ty = cy + Math.sin(p.angle) * Math.max(20, dist - tailLen);
          ctx.save();
          ctx.globalAlpha = alpha * 0.34;
          ctx.strokeStyle = color;
          ctx.lineWidth = 1.1;
          ctx.beginPath();
          ctx.moveTo(tx, ty);
          ctx.lineTo(x, y);
          ctx.stroke();
          ctx.restore();
        }

        ctx.save();
        ctx.translate(x, y);
        ctx.rotate(p.angle + Math.PI / 2 + p.spin * eased);
        ctx.globalAlpha = Math.min(1, alpha);
        ctx.strokeStyle = color;
        ctx.fillStyle = color;
        drawFillMarkPath(ctx, size);
        ctx.restore();
      }
    }

    function tick(now) {
      const dt = Math.min(0.05, (now - lastTime) / 1000);
      lastTime = now;
      if (running && !reducedMotion) renderFrame(dt);
      requestAnimationFrame(tick);
    }

    const parent = canvas.parentElement;
    if (parent && !reducedMotion) {
      parent.addEventListener('pointermove', e => {
        const rect = parent.getBoundingClientRect();
        pointerX = (e.clientX - rect.left) / Math.max(1, rect.width);
        pointerY = (e.clientY - rect.top) / Math.max(1, rect.height);
      });
    }

    if ('IntersectionObserver' in window) {
      new IntersectionObserver(entries => {
        running = entries[0]?.isIntersecting ?? true;
      }, { threshold: 0.02 }).observe(canvas);
    }

    resize();
    window.addEventListener('resize', resize);
    if (reducedMotion) renderFrame(0);
    else requestAnimationFrame(tick);
    return { redraw: () => renderFrame(0) };
  }

  function initScrollZoom() {
    if (reducedMotion) return;
    const targets = [...doc.querySelectorAll('[data-scroll-zoom]')];
    if (!targets.length) return;
    let raf = 0;
    function update() {
      raf = 0;
      const vh = window.innerHeight || 900;
      for (const el of targets) {
        const rect = el.getBoundingClientRect();
        const centerDist = (rect.top + rect.height * 0.5 - vh * 0.5) / vh;
        const closeness = Math.max(0, 1 - Math.abs(centerDist) * 1.1);
        const scale = 0.962 + closeness * 0.038;
        const shiftY = Math.max(-14, Math.min(14, centerDist * 16));
        el.style.transform = `translate3d(0, ${shiftY.toFixed(1)}px, 0) scale(${scale.toFixed(4)})`;
      }
    }
    const schedule = () => { if (!raf) raf = requestAnimationFrame(update); };
    window.addEventListener('scroll', schedule, { passive: true });
    window.addEventListener('resize', schedule, { passive: true });
    update();
  }

  function applyTheme(next) {
    if (next === 'dark' || next === 'light') {
      root.setAttribute('data-theme', next);
      localStorage.setItem('fill-theme', next);
    }
    const dark = isDarkNow();
    const mark = doc.getElementById('brand-mark');
    if (mark) mark.src = dark ? 'assets/mark-dark.svg' : 'assets/mark.svg';
    const themeUse = doc.querySelector('#theme use');
    if (themeUse) themeUse.setAttribute('href', dark ? '#sun' : '#moon');
    heroRadiant?.redraw();
    burstRadiant?.redraw();
  }

  function updateRhythmUI() {
    const state = rhythmStates[rhythmMode];
    if (!state) return;
    const hud = doc.getElementById('rhythm-hud');
    const hudText = doc.getElementById('rhythm-hud-text');
    const title = doc.getElementById('radiance-title');
    if (hud) hud.setAttribute('data-tone', rhythmMode);
    if (hudText) hudText.textContent = tr(state.hudZh, state.hudEn);
    if (title) title.textContent = tr(state.titleZh, state.titleEn);
  }

  function renderQuotas() {
    const list = doc.getElementById('quota-list');
    const mb = doc.getElementById('mb-status');
    const dot = doc.getElementById('mb-dot');
    const note = doc.getElementById('inspect-note');
    if (!list) return;
    if (dot) dot.classList.toggle('fault', faultMode);
    if (mb) mb.textContent = faultMode ? 'Antigravity · —' : 'Antigravity · 48%';
    if (note) note.textContent = faultMode ? tr('读取异常 · —', 'Offline · —') : tr('本机只读', 'Local read-only');
    list.innerHTML = sampleQuotas.map(q => {
      const pct = faultMode ? null : q.pct;
      const crit = !faultMode && pct <= 20;
      const val = pct === null ? '—' : `${pct}%`;
      const meta = faultMode ? '—' : tr(q.metaZh, q.metaEn);
      return `<div class="q-row">
        <div class="q-top"><span class="q-name">${q.name}</span><span class="q-val mono${crit ? ' crit' : ''}">${val}</span></div>
        <div class="q-bar"><div class="q-fill${crit ? ' crit' : ''}" style="width:${pct === null ? 0 : pct}%"></div></div>
        <div class="q-meta">${meta}</div>
      </div>`;
    }).join('');
  }

  function updateShot(animate = false) {
    const shot = doc.getElementById('shot');
    const photoImg = doc.getElementById('photo-img');
    const cap = doc.getElementById('shot-caption');
    const src = `assets/film/${currentScene}-${lang}.webp?v=${assetVersion}`;
    if (shot) {
      if (animate && !reducedMotion) {
        shot.classList.add('switching');
        setTimeout(() => { shot.src = src; shot.classList.remove('switching'); }, 120);
      } else {
        shot.src = src;
      }
    }
    if (photoImg) photoImg.src = src;
    if (cap && scenes[currentScene]) cap.textContent = tr(scenes[currentScene].zh, scenes[currentScene].en);
  }

  function updateCards() {
    const suffix = (lang === 'en' ? '-en' : '') + (cardTheme === 'dark' ? '-dark' : '');
    const stats = doc.getElementById('card-stats');
    const daily = doc.getElementById('card-daily');
    const grid = doc.getElementById('card-grid');
    if (stats) stats.src = `assets/sample-stats${suffix}.svg`;
    if (daily) daily.src = `assets/sample-daily${suffix}.svg`;
    if (grid) grid.setAttribute('data-card-surface', cardTheme);
  }

  function updateEstimator() {
    if (typeof estimateCost !== 'function') return;
    const inputs = [...doc.querySelectorAll('.bill-grid input')];
    const shares = [...doc.querySelectorAll('.bill-grid [data-share]')];
    const totalEl = doc.getElementById('bill-total');
    const noteEl = doc.getElementById('bill-note');
    const res = estimateCost(inputs.map(i => i.value));
    if (totalEl) totalEl.textContent = res.label;
    shares.forEach((el, idx) => {
      const s = res.shares[idx];
      el.textContent = Number.isFinite(s) ? `${Math.round(s)}%` : '—';
    });
    const invalidAny = Array.isArray(res.invalid) ? res.invalid.some(Boolean) : Boolean(res.invalid);
    if (noteEl) {
      noteEl.textContent = invalidAny
        ? tr('请输入有效非负数值。', 'Enter valid non-negative numbers.')
        : tr('Token 数与每百万美元单价。', 'Tokens & USD per 1M.');
    }
  }

  function applyLanguage(next) {
    lang = next;
    root.lang = lang === 'en' ? 'en' : 'zh-Hans';
    doc.title = tr('Fill 盏 · 满盏有数，静候回流', 'Fill · Measured to the rim, quiet till reset');
    doc.querySelectorAll('[data-en]').forEach(el => {
      if (!el.dataset.zh) el.dataset.zh = el.textContent;
      el.textContent = lang === 'en' ? el.dataset.en : el.dataset.zh;
    });
    doc.querySelectorAll('[data-label]').forEach(el => {
      if (!el.dataset.zhLabel) el.dataset.zhLabel = el.getAttribute('aria-label') || '';
      el.setAttribute('aria-label', lang === 'en' ? el.dataset.label : el.dataset.zhLabel);
    });
    const langBtn = doc.getElementById('language');
    if (langBtn) {
      langBtn.textContent = lang === 'en' ? '中文' : 'EN';
      langBtn.href = lang === 'en' ? '?lang=zh' : '?lang=en';
    }
    const posterImg = doc.getElementById('film-poster-img');
    const video = doc.getElementById('film-player');
    const posterSrc = `assets/film/poster-${lang}.jpg?v=${assetVersion}`;
    if (posterImg) posterImg.src = posterSrc;
    if (video) video.poster = posterSrc;
    updateRhythmUI();
    updateShot(false);
    updateCards();
    renderQuotas();
    updateEstimator();
    requestAnimationFrame(syncAllRails);
  }

  // Initialize Kinetic Fields & Draggable Liquid Glass Rails
  const heroRadiant = initRadiantCanvas('hero-radiant', {
    count: 54, baseSpeed: 0.085, minSize: 13, maxSize: 30,
    maxAlpha: 0.22, parallax: 26, trails: true, interactive: false
  });
  const burstRadiant = initRadiantCanvas('radiant-burst', {
    count: 124, baseSpeed: 0.18, minSize: 13, maxSize: 42,
    maxAlpha: 0.58, parallax: 48, trails: true, interactive: true
  });
  initScrollZoom();

  const rhythmRail = doc.querySelector('[data-glass-rail="rhythm"]');
  if (rhythmRail) initGlassRail(rhythmRail, btn => { rhythmMode = btn.dataset.rhythm; updateRhythmUI(); });

  const sceneRail = doc.querySelector('[data-glass-rail="scene"]');
  if (sceneRail) initGlassRail(sceneRail, btn => { currentScene = btn.dataset.scene; updateShot(true); });

  const inspectRail = doc.querySelector('[data-glass-rail="inspect"]');
  if (inspectRail) initGlassRail(inspectRail, btn => { faultMode = (btn.id === 'inspect-fault'); renderQuotas(); });

  const cardRail = doc.querySelector('[data-glass-rail="cardTheme"]');
  if (cardRail) initGlassRail(cardRail, btn => { cardTheme = btn.dataset.cardTheme; updateCards(); });

  if (!reducedMotion && 'IntersectionObserver' in window) {
    root.classList.add('js-ready');
    const io = new IntersectionObserver(entries => {
      entries.forEach(entry => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          io.unobserve(entry.target);
        }
      });
    }, { threshold: 0.08, rootMargin: '0px 0px -24px 0px' });
    doc.querySelectorAll('.reveal').forEach(el => io.observe(el));
  }

  applyTheme(localStorage.getItem('fill-theme'));

  doc.getElementById('theme')?.addEventListener('click', () => applyTheme(isDarkNow() ? 'light' : 'dark'));
  doc.getElementById('language')?.addEventListener('click', e => { e.preventDefault(); applyLanguage(lang === 'en' ? 'zh' : 'en'); });

  const mobileBtn = doc.getElementById('mobile');
  const navLinks = doc.getElementById('links');
  mobileBtn?.addEventListener('click', () => {
    const open = navLinks.classList.toggle('open');
    mobileBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
  });
  navLinks?.querySelectorAll('a').forEach(a => a.addEventListener('click', () => {
    navLinks.classList.remove('open');
    mobileBtn?.setAttribute('aria-expanded', 'false');
  }));

  doc.querySelectorAll('.bill-grid input').forEach(inp => inp.addEventListener('input', updateEstimator));

  doc.querySelectorAll('[data-copy-brew]').forEach(btn => {
    btn.addEventListener('click', async () => {
      try { await navigator.clipboard.writeText('brew install --cask runezyq/tap/fill'); } catch {}
      const use = btn.querySelector('use');
      if (use) { use.setAttribute('href', '#check'); setTimeout(() => use.setAttribute('href', '#copy'), 1600); }
    });
  });

  const filmDialog = doc.getElementById('film');
  const video = doc.getElementById('film-player');
  function openFilm(e) {
    if (e) e.preventDefault();
    if (!filmDialog || !video) return;
    const src = lang === 'en' ? video.dataset.srcEn : video.dataset.srcZh;
    if (video.getAttribute('src') !== src) video.setAttribute('src', src);
    filmDialog.showModal();
    video.play().catch(() => {});
  }
  doc.getElementById('watch')?.addEventListener('click', openFilm);
  doc.getElementById('hero-play-film')?.addEventListener('click', openFilm);
  filmDialog?.addEventListener('close', () => { if (video) video.pause(); });

  const photoDialog = doc.getElementById('photo');
  doc.getElementById('open-shot')?.addEventListener('click', () => photoDialog?.showModal());
  doc.querySelectorAll('[data-close-dialog]').forEach(btn => btn.addEventListener('click', () => btn.closest('dialog')?.close()));
  doc.querySelectorAll('dialog').forEach(dlg => dlg.addEventListener('click', e => { if (e.target === dlg) dlg.close(); }));

  applyLanguage(lang);
})();
