'use strict';

// The numeric label and the four quota meters are authoritative. Artwork is an
// enhancement. Never keep a previous reading on screen after a decode failure.
function createWaterGauge(figure, reducedMotion) {
  const canvas = figure.querySelector('canvas');
  const still = figure.querySelector('img');
  const plate = figure.querySelector('.instrument');
  const context = canvas.getContext('2d');
  const frames = new Map();
  const stills = new Map();
  const file = (name) => 'assets/water/' + name + '.webp';
  let revision = 0;
  let frameId = 0;
  let shown = 22;
  let requested = 22;
  let stale = false;

  function load(cache, key, src) {
    if (!cache.has(key)) {
      const image = new Image();
      image.src = src;
      cache.set(key, image.decode().then(() => image).catch(() => {
        cache.delete(key);
        return null;
      }));
    }
    return cache.get(key);
  }

  // Keep the first non-zero and last non-full samples distinct from the limits.
  const frame = percent => percent === 1 ? 51 : percent === 99 ? 52 :
    percent === 55 ? 53 : Math.round(percent / 2);
  const sheet = part => load(frames, part, file('scale-' + part));
  const highRes = n => [22, 55, 68, 72].includes(n);
  const artwork = n => highRes(n) ? load(stills, n, file('level-' + n)) : null;
  const canMove = () => !reducedMotion.matches && !document.hidden &&
    !document.documentElement.hasAttribute('data-keys') && plate.getBoundingClientRect().bottom > 0;

  function prime() {
    if (!canMove() || !context) return;
    sheet(0);
    sheet(1);
  }

  function placeLabel(n) {
    // Move the leader with the rendered meniscus, including rapid reversals.
    figure.style.setProperty('--level-y', (75 - Math.sqrt(n / 100) * 36) + '%');
  }

  function paint(n, plates) {
    const i = frame(n);
    const index = i % 27;
    const texture = plates[Math.floor(i / 27)];
    if (!context || !texture) return false;
    context.clearRect(0, 0, 400, 264);
    context.drawImage(texture, index % 5 * 400, Math.floor(index / 5) * 264, 400, 264, 0, 0, 400, 264);
    still.hidden = true;
    canvas.hidden = false;
    shown = n;
    placeLabel(n);
    return true;
  }

  async function update(n, missing = false, immediate = false) {
    requested = n;
    stale = missing;
    const rev = ++revision;
    cancelAnimationFrame(frameId);
    figure.toggleAttribute('data-stale', missing);
    if (missing) { placeLabel(22); return; }
    const from = shown;
    const motion = canMove() && !immediate && n !== from && context;
    const single = artwork(n);
    const first = frame(n) < 27;
    const [detail, low, high] = await Promise.all([
      single, motion || (!single && first) ? sheet(0) : null,
      motion || (!single && !first) ? sheet(1) : null
    ]);
    if (rev !== revision) return;
    const plates = [low, high];
    const finish = () => {
      placeLabel(n);
      if (detail) {
        still.src = detail.src;
        still.hidden = false;
        canvas.hidden = true;
        shown = n;
      } else if (!paint(n, plates)) {
        still.hidden = true;
        canvas.hidden = true;
      }
    };

    if (!motion || !low || !high || !canMove()) { finish(); return; }
    // One bounded, interruptible transition. Never loop while the page is idle.
    const begin = performance.now();
    let previous = -1;
    function advance(now) {
      if (rev !== revision) return;
      const t = Math.max(0, Math.min(1, (now - begin) / 520));
      if (t >= 1 || reducedMotion.matches) { finish(); return; }
      const s = t * t * (3 - 2 * t);
      const value = Math.round(from + (n - from) * s);
      if (value !== previous) paint(value, plates);
      previous = value;
      frameId = requestAnimationFrame(advance);
    }
    frameId = requestAnimationFrame(advance);
  }

  const inputs = figure.querySelector('.readings');
  inputs.addEventListener('pointerenter', prime, {passive:true});
  inputs.addEventListener('pointerdown', prime, {passive:true});
  reducedMotion.addEventListener('change', () => update(requested, stale, true));
  document.addEventListener('visibilitychange', () => {
    if (!document.hidden) update(requested, stale, true);
  });
  return update;
}
