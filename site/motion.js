'use strict';

// The buttons remain native buttons. Dragging is optional and commits exactly once on release.
(() => {
  for (const track of document.querySelectorAll('.switch, .keys')) {
    const buttons = Array.from(track.querySelectorAll('button'));
    const activate = index => {
      const btn = buttons[index];
      btn.focus({preventScroll:true});
      btn.click();
    };
    track.addEventListener('keydown', event => {
      if (event.metaKey || event.ctrlKey || event.altKey) return;
      const i = buttons.indexOf(event.target);
      if (i < 0) return;
      const index = {ArrowLeft:Math.max(i - 1, 0), ArrowRight:Math.min(i + 1, buttons.length - 1),
        Home:0, End:buttons.length - 1}[event.key];
      if (typeof index !== 'number') return;
      event.preventDefault();
      activate(index);
    });
    let drag = null;
    let blockPointerClick = false;
    function stop() {
      const id = drag?.id;
      if (id == null) return;
      drag = null;
      if (track.hasPointerCapture(id)) track.releasePointerCapture(id);
      track.removeAttribute('data-drag');
      track.style.removeProperty('--drag-x');
    }
    track.addEventListener('pointerdown', event => {
      if (!event.isPrimary || event.button !== 0 || drag) return;
      blockPointerClick = false;
      const rect = track.getBoundingClientRect();
      const current = track.querySelector('[aria-pressed=true]');
      if (!current || !rect.width) return;
      const centers = buttons.map(b => {
        const box = b.getBoundingClientRect();
        return box.left + box.width / 2;
      });
      drag = {id:event.pointerId, start:event.clientX, y:event.clientY, centers,
        origin:centers[buttons.indexOf(current)], moving:false, next:0};
    });
    track.addEventListener('pointermove', event => {
      if (!drag || event.pointerId !== drag.id) return;
      const x = event.clientX;
      if (!drag.moving) {
        const dx = Math.abs(x - drag.start), dy = Math.abs(event.clientY - drag.y);
        if (dy > dx && dy > 6) return stop();
        if (dx < 5) return;
        drag.moving = true;
        track.setPointerCapture(event.pointerId);
        track.setAttribute('data-drag','');
      }
      const pts = drag.centers;
      drag.next = pts.reduce((best,c,i) => Math.abs(c - x) < Math.abs(pts[best] - x) ? i : best,0);
      const clamped = Math.max(pts[0], Math.min(pts[pts.length - 1], x));
      track.style.setProperty('--drag-x', (clamped - drag.origin) + 'px');
    });
    track.addEventListener('pointerup', event => {
      if (!drag || event.pointerId !== drag.id) return;
      const {moving, next} = drag;
      stop();
      if (moving) {
        blockPointerClick = true;
        activate(next);
      }
    });
    track.addEventListener('click', event => {
      if (blockPointerClick && event.detail > 0) {
        blockPointerClick = false;
        event.stopImmediatePropagation();
        event.preventDefault();
      }
    },true);
    track.addEventListener('pointerleave', event => {
      if (!drag?.moving && drag?.id === event.pointerId) stop();
    });
    track.addEventListener('lostpointercapture', event => {
      if (drag && event.target === track && drag.id === event.pointerId) stop();
    });
    track.addEventListener('pointercancel', stop);
    track.addEventListener('dragstart', e => e.preventDefault());
    window.addEventListener('blur', stop);
    window.addEventListener('resize', stop, {passive:true});
    document.addEventListener('keydown', event => {
      if (event.key === 'Escape' && drag) {
        event.stopImmediatePropagation();
        event.preventDefault();
        stop();
      }
    }, true);
  }

  // Only the narrow rim bends the backdrop. Text and the center stay clear.
  // WebKit uses the CSS glass with native blur. Build one small map per size on capable browsers.
  const reduced = matchMedia('(prefers-reduced-transparency: reduce)');
  if (!window.ResizeObserver || !window.SVGFEImageElement ||
      !CSS.supports('backdrop-filter','url("#probe")') || !window.chrome) return;
  const ns = 'http://www.w3.org/2000/svg';
  function add(parent,tag,attributes) {
    const node = document.createElementNS(ns,tag);
    for (const [key,value] of Object.entries(attributes)) node.setAttribute(key,value);
    return parent.appendChild(node);
  }
  const filters = add(document.querySelector('.symbols'),'defs',{});
  function rim(width,height,radius,rimSize) {
    const map = document.createElement('canvas');
    const factor = Math.min(1, 680 / width, 340 / height);
    map.width = Math.round(width * factor);
    map.height = Math.round(height * factor);
    const context = map.getContext('2d');
    const data = context.createImageData(map.width,map.height);
    const r = Math.min(radius, width/2, height/2);
    const innerW = width / 2 - r, innerH = height / 2 - r;
    for (let row=0; row<map.height; row++) {
      const y = (row + .5) * height / map.height - height / 2;
      const dy = y - Math.max(-innerH, Math.min(innerH,y));
      for (let col=0; col<map.width; col++) {
        const x = (col + .5) * width / map.width - width / 2;
        const dx = x - Math.max(-innerW, Math.min(innerW,x));
        const len = Math.sqrt(dx*dx + dy*dy);
        const t = (r - len) / rimSize;
        const bend = t < 0 || t > 1 || len === 0 ? 0 : 124 * (1 - t) ** 2 / len;
        const offset = 4 * (row * map.width + col);
        data.data[offset] = 127.5 - dx * bend;
        data.data[offset+1] = 127.5 - dy * bend;
        data.data[offset+2] = 128;
        data.data[offset+3] = 255;
      }
    }
    context.putImageData(data,0,0);
    return map.toDataURL();
  }
  for (const [selector,id,depth] of [['.nav','rail',10],['.popover','panel',8]]) {
    const surface = document.querySelector(selector);
    const filter = add(filters,'filter',{id:'optical-'+id,x:'0%',y:'0%',width:'100%',height:'100%','color-interpolation-filters':'sRGB'});
    const source = add(filter,'feImage',{x:0,y:0,width:'100%',height:'100%',preserveAspectRatio:'none',result:'map'});
    add(filter,'feDisplacementMap',{in:'SourceGraphic',in2:'map',xChannelSelector:'R',yChannelSelector:'G',scale:depth*2.2});
    let last = '', timer;
    function refresh() {
      if (reduced.matches) return;
      const w = surface.offsetWidth, h = surface.offsetHeight;
      const size = w + 'x' + h;
      if (!w || !h || size === last) return;
      last = size;
      const radius = parseFloat(getComputedStyle(surface).borderTopLeftRadius);
      source.setAttribute('href',rim(w,h,radius,depth));
      surface.classList.add('refracting');
    }
    new ResizeObserver(() => {
      clearTimeout(timer);
      timer = setTimeout(refresh,130);
    }).observe(surface);
    reduced.addEventListener('change',refresh);
    refresh();
  }
})();
