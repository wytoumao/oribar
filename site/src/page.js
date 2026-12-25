// Behaviour of the page. Everything readable is already in the HTML; this only makes it move.
// build.mjs puts core.js, sheets.js and the words of one language (DATA and UI) in front of it.
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const still = matchMedia('(prefers-reduced-motion: reduce)');
const touch = matchMedia('(hover: none)');

const top_ = $('.top');
const onScroll = () => top_.classList.toggle('stuck', scrollY > 8);
addEventListener('scroll', onScroll, { passive: true });
onScroll();

async function copy(text) {
  try { await navigator.clipboard.writeText(text); return true; } catch { /* fall through */ }
  const t = document.createElement('textarea');
  t.value = text; t.style.cssText = 'position:fixed;opacity:0';
  document.body.append(t); t.select();
  let ok = false;
  try { ok = document.execCommand('copy'); } catch { /* blocked */ }
  t.remove();
  return ok;
}
const show = (sel) => $(sel).scrollIntoView({ behavior: still.matches ? 'auto' : 'smooth' });
// The first launch needs a manual step, so bring that part up once the download has started.
const afterDownload = () => setTimeout(() => show('#install'), 700);
$$('[data-dmg]').forEach((a) => a.addEventListener('click', afterDownload));
const visit = (url) => {
  const dmg = url.endsWith('.dmg');
  if (url[0] === '#') return show(url);
  if (dmg && touch.matches) return show('#install');
  const a = Object.assign(document.createElement('a'), { href: url }, dmg ? {} : { target: '_blank', rel: 'noopener' });
  document.body.append(a); a.click(); a.remove();
  if (dmg) afterDownload();
};
$$('[data-copy]').forEach((b) => {
  const label = b.querySelector('span') || b, was = label.textContent;
  b.addEventListener('click', async () => {
    label.textContent = await copy(b.dataset.copy) ? UI.copied : UI.copyFailed;
    setTimeout(() => { label.textContent = was; }, 1800);
  });
});

/* ---------- the folding sheet ---------- */
(() => {
  const svg = $('.fold svg'), button = $('.fold');
  if (!svg) return;
  const NS = 'http://www.w3.org/2000/svg';
  const el = (n, a, p) => { const e = document.createElementNS(NS, n); for (const k in a) e.setAttribute(k, a[k]); p && p.append(e); return e; };
  const S = { c: [50, 50], l: [14, 50], tl: [14, 14], t: [50, 14], tr: [86, 14], r: [86, 50], br: [86, 86], b: [50, 86], bl: [14, 86] };
  const D = { tail: [19, 63], chest: [44, 62], belly: [64, 55], beak: [84, 40], crown: [71, 35], neck: [58, 43], top: [38, 17], back: [24, 31], spine: [47, 47], ta: [56, 57], tb: [16, 76], tc: [33, 72] };
  // Eight creased triangles of the practice sheet, and the facet of the bird each one becomes.
  // `at` is the folding order, clockwise from the top right corner.
  const F = [
    { s: ['c', 'bl', 'l'], d: ['ta', 'tb', 'tc'], fill: '#10B981', at: 5, gone: true },
    { s: ['c', 'l', 'tl'], d: ['spine', 'back', 'neck'], fill: 'g-far', at: 6 },
    { s: ['c', 'b', 'bl'], d: ['spine', 'chest', 'tail'], fill: 'g-belly', at: 4 },
    { s: ['c', 'r', 'br'], d: ['neck', 'belly', 'chest'], fill: 'g-mid', at: 2 },
    { s: ['c', 'br', 'b'], d: ['neck', 'chest', 'spine'], fill: 'g-mid', at: 3 },
    { s: ['c', 'tl', 't'], d: ['spine', 'top', 'neck'], fill: 'g-hero', at: 7 },
    { s: ['c', 't', 'tr'], d: ['neck', 'crown', 'beak'], fill: '#0EA5E9', at: 0 },
    { s: ['c', 'tr', 'r'], d: ['neck', 'beak', 'belly'], fill: '#0369A1', at: 1 },
  ];
  const path = (p) => 'M' + p.map((v) => v.map((n) => +n.toFixed(3)).join(' ')).join('L') + 'Z';
  const affine = (a, b) => {
    const [[x0, y0], [x1, y1], [x2, y2]] = a, [[u0, v0], [u1, v1], [u2, v2]] = b;
    const k = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
    const A = ((u1 - u0) * (y2 - y0) - (u2 - u0) * (y1 - y0)) / k, C = ((u2 - u0) * (x1 - x0) - (u1 - u0) * (x2 - x0)) / k;
    const B = ((v1 - v0) * (y2 - y0) - (v2 - v0) * (y1 - y0)) / k, E = ((v2 - v0) * (x1 - x0) - (v1 - v0) * (x2 - x0)) / k;
    return [A, B, C, E, u0 - A * x0 - C * y0, v0 - B * x0 - E * y0].map((n) => n.toFixed(5)).join(' ');
  };
  const defs = el('defs', {}, svg);
  const g = el('g', { class: 'move' }, svg);
  const trail = el('path', { d: 'M16 76Q34 74 56 57', fill: 'none', stroke: 'url(#g-trail)', 'stroke-width': 1.4, 'stroke-linecap': 'round', opacity: 0 }, g);
  F.forEach((f, i) => {
    f.S = f.s.map((k) => S[k]); f.T = f.d.map((k) => D[k]);
    const clip = el('clipPath', { id: 'fc' + i }, defs);
    el('path', { d: path(f.S) }, clip);
    let paint = f.fill;
    if (paint.startsWith('g-')) {
      const grad = $('#' + paint).cloneNode(true);
      grad.id = 'fg' + i;
      grad.setAttribute('gradientTransform', `matrix(${affine(f.T, f.S)})`);
      defs.append(grad);
      paint = `url(#fg${i})`;
    }
    f.g = el('g', {}, g);
    f.paper = el('g', {}, f.g);
    el('path', { d: path(f.S), fill: '#fff', stroke: '#fff', 'stroke-width': .3, 'stroke-linejoin': 'round' }, f.paper);
    const ink = el('g', { 'clip-path': `url(#fc${i})` }, f.paper);
    el('path', { d: 'M14 50H86M50 14V86M14 14 86 86M86 14 14 86', class: 'crease' }, ink);
    el('path', { d: 'M14 14H86V86H14Z', class: 'edge' }, ink);
    el('path', { d: '/*GLYPH*/', fill: '#0B1B2B' }, ink);
    f.front = el('path', { d: path(f.S), fill: paint, stroke: paint, 'stroke-width': .35, 'stroke-linejoin': 'round' }, f.g);
    f.shade = el('path', { d: path(f.S), fill: '#04142e', opacity: 0 }, f.g);
  });
  // One whole sheet covers the eight pieces until the first fold, so no seams show.
  const whole = el('g', {}, g);
  el('path', { d: 'M14 14H86V86H14Z', fill: '#fff' }, whole);
  el('path', { d: 'M14 50H86M50 14V86M14 14 86 86M86 14 14 86', class: 'crease' }, whole);
  el('path', { d: 'M14.175 14.175H85.825V85.825H14.175Z', class: 'edge', style: 'stroke-width:.35' }, whole);
  el('path', { d: '/*GLYPH*/', fill: '#0B1B2B' }, whole);
  const crease = el('path', { fill: 'none', stroke: '#fff', 'stroke-opacity': .38, 'stroke-width': .45, opacity: 0 }, g);
  // page.css hides the finished bird for the first 1.2 s. If this script comes later than that, the bird
  // has been seen and stays folded.
  const paint = performance.getEntriesByName('first-contentful-paint')[0], late = paint && performance.now() - paint.startTime > 1100;
  $('.still', svg).remove();

  const ease = (x) => (x <= 0 ? 0 : x >= 1 ? 1 : x < .5 ? 4 * x * x * x : 1 - (-2 * x + 2) ** 3 / 2);
  const spin = ([x, y], [cx, cy], a) => { const s = Math.sin(a), c = Math.cos(a); return [cx + (x - cx) * c - (y - cy) * s, cy + (x - cx) * s + (y - cy) * c]; };
  let fold = 1, flap = 0;
  function draw() {
    const tip = spin(D.top, D.neck, flap), back = spin(D.back, D.neck, flap * .7);
    F.forEach((f) => {
      const e = ease((fold - f.at * .062) / .5);
      const p = f.S.map((s, k) => {
        const key = f.d[k], t = key === 'top' ? tip : key === 'back' ? back : f.T[k];
        return [s[0] + (t[0] - s[0]) * e, s[1] + (t[1] - s[1]) * e];
      });
      // Turn the facet over about its first edge on the way: white back first, coloured front after.
      const [a, b, c] = p, dx = b[0] - a[0], dy = b[1] - a[1], q = ((c[0] - a[0]) * dx + (c[1] - a[1]) * dy) / (dx * dx + dy * dy || 1);
      const foot = [a[0] + dx * q, a[1] + dy * q], w = Math.max(.02, Math.abs(Math.cos(Math.PI * e)));
      p[2] = [foot[0] + (c[0] - foot[0]) * w, foot[1] + (c[1] - foot[1]) * w];
      f.g.setAttribute('transform', `matrix(${affine(f.S, p)})`);
      const front = e > .5;
      f.paper.style.display = front ? 'none' : '';
      f.front.style.display = front ? '' : 'none';
      f.shade.setAttribute('opacity', (.34 * Math.sin(Math.PI * e)).toFixed(3));
      if (f.gone) f.g.setAttribute('opacity', e > .8 ? Math.max(0, 1 - (e - .8) * 6).toFixed(3) : 1);
    });
    whole.style.display = fold < .004 ? '' : 'none';
    const end = Math.max(0, (fold - .86) / .14);
    trail.setAttribute('opacity', end.toFixed(3));
    crease.setAttribute('opacity', end.toFixed(3));
    crease.setAttribute('d', `M${tip.join(' ')}L${D.spine.join(' ')}L${D.neck.join(' ')}L${D.beak.join(' ')}`);
  }
  let raf = 0;
  const run = (ms, step, done) => {
    cancelAnimationFrame(raf);
    const t0 = performance.now();
    const tick = (now) => {
      const x = Math.min(1, (now - t0) / ms);
      step(x); draw();
      if (x < 1) raf = requestAnimationFrame(tick); else done && done();
    };
    raf = requestAnimationFrame(tick);
  };
  const beat = () => run(1150, (x) => { flap = -.42 * Math.exp(-3.2 * x) * Math.sin(x * Math.PI * 4); }, () => { flap = 0; draw(); });
  const go = (to, then) => {
    if (still.matches) { fold = to; flap = 0; draw(); return; }
    const from = fold; flap = 0;
    run(1900 * Math.abs(to - from) || 1, (x) => { fold = from + (to - from) * x; }, then);
  };
  let folded = true;
  button.addEventListener('click', () => { folded = !folded; go(folded ? 1 : 0, folded ? beat : null); });
  button.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse' && folded && fold === 1 && !still.matches) beat(); });
  if (still.matches || location.hash || late) { fold = 1; draw(); } else {
    fold = 0; draw();
    setTimeout(() => { if (folded) go(1, beat); }, 900);
  }
})();

/* ---------- the live launcher ---------- */
(() => {
  const data = Core.prepare(DATA), t = data.t;
  const root = $('#launcher'), input = $('#q'), list = $('#lb-list'), prev = $('#lb-prev'), dock = $('#lb-dock'), toast = $('#lb-toast');
  const chips = $$('.try button');
  let rows = [], sel = 0, filesFirst = false, timer = 0;

  const say = (msg) => { toast.textContent = msg; toast.classList.add('on'); clearTimeout(timer); timer = setTimeout(() => toast.classList.remove('on'), 2600); };
  function paint() {
    list.innerHTML = rows.length ? Core.listHTML(rows, sel, t) : `<p class="empty">${UI.empty}</p>`;
    paintSide();
  }
  function paintSide() {
    prev.innerHTML = Core.previewHTML(rows[sel], t);
    dock.innerHTML = Core.dockHTML(rows[sel], t);
    input.setAttribute('aria-expanded', String(rows.length > 0));
    if (rows.length) input.setAttribute('aria-activedescendant', 'r' + sel); else input.removeAttribute('aria-activedescendant');
  }
  function look(q) {
    rows = Core.search(q, data, filesFirst); sel = 0; paint(); list.scrollTop = 0;
    chips.forEach((c) => c.setAttribute('aria-pressed', String(c.dataset.q === q.trim())));
  }
  function pick(i) {
    if (!rows.length) return;
    sel = (i + rows.length) % rows.length;
    $$('.row', list).forEach((r, k) => r.setAttribute('aria-selected', String(k === sel)));
    const r = $('#r' + sel);
    if (r.offsetTop < list.scrollTop + 34) list.scrollTop = sel ? r.offsetTop - 34 : 0;
    else if (r.offsetTop + 60 > list.scrollTop + list.clientHeight) list.scrollTop = r.offsetTop + 60 - list.clientHeight;
    paintSide();
  }
  async function act(id) {
    const r = rows[sel];
    if (!r) return;
    const put = async (text) => say(await copy(text) ? Core.fill(UI.put, { x: text }) : UI.putFailed);
    if (id === 'go') return visit(r.url);
    if (id === 'copy-result') return put(r.calc.text);
    if (id === 'copy-rmb') return put(r.calc.cn);
    if (id === 'copy-formula') return put(r.calc.expression);
    if (id === 'copy-url') return put(r.url);
    if (id === 'run' && r.id === 'switchdarkmode') {
      const dark = root.dataset.theme !== 'dark';
      root.dataset.theme = dark ? 'dark' : 'light';
      return say(dark ? UI.dark : UI.light);
    }
    const label = (t.actions[r.kind].find((a) => a[0] === id) || [])[2];
    if (id === 'open') return say(Core.fill(UI.open, { x: r.title }));
    if (r.kind === 'command') return say(Core.fill(UI.run, { x: r.alt || r.title }));
    if (r.kind === 'window') return say(UI.window);
    say(Core.fill(UI.later, { x: label }));
  }

  let demo = 0;
  const stop = () => { clearTimeout(demo); demo = -1; };
  input.addEventListener('input', () => { stop(); look(input.value); });
  input.addEventListener('keydown', (e) => {
    if (e.isComposing) return;
    if (e.key === 'ArrowDown') { e.preventDefault(); pick(sel + 1); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); pick(sel - 1); }
    else if (e.key === 'Enter') { e.preventDefault(); const m = $('[data-main]', dock); m && act(m.dataset.act); }
    else if (e.key === 'Escape') { if (input.value) { input.value = ''; look(''); } else input.blur(); }
  });
  list.addEventListener('click', (e) => { const r = e.target.closest('.row'); if (r) { pick(+r.dataset.i); if (!touch.matches) input.focus(); } });
  list.addEventListener('dblclick', (e) => { if (e.target.closest('.row')) { const m = $('[data-main]', dock); m && act(m.dataset.act); } });
  dock.addEventListener('click', (e) => { const b = e.target.closest('.act'); if (b) act(b.dataset.act); });
  $$('.seg button', root).forEach((b) => b.addEventListener('click', () => {
    filesFirst = b.dataset.first === 'doc';
    $$('.seg button', root).forEach((o) => o.setAttribute('aria-pressed', String(o === b)));
    look(input.value);
  }));
  root.addEventListener('pointerdown', stop);
  input.addEventListener('focus', stop);
  chips.forEach((c) => c.addEventListener('click', () => {
    stop(); input.value = c.dataset.q; look(c.dataset.q);
    if (!touch.matches) { input.focus({ preventScroll: true }); input.select(); }
  }));
  addEventListener('keydown', (e) => {
    if (e.altKey && !e.metaKey && !e.ctrlKey && e.code === 'Space') { e.preventDefault(); stop(); root.scrollIntoView({ block: 'center', behavior: still.matches ? 'auto' : 'smooth' }); input.focus({ preventScroll: true }); input.select(); }
  });

  // Shows the other examples once if nobody touches it, then rests on the first one.
  const tour = UI.tour;
  look(tour.at(-1));
  const type = (word, n, next) => { if (demo === -1) return; input.value = word.slice(0, n); look(input.value); demo = setTimeout(() => (n < word.length ? type(word, n + 1, next) : next()), n < word.length ? 85 : 2900); };
  const start = (i) => { if (i < tour.length && demo !== -1) type(tour[i], 1, () => start(i + 1)); };
  if (!still.matches && !location.hash) {
    const seen = new IntersectionObserver((es) => { if (es[0].isIntersecting) { seen.disconnect(); if (demo !== -1) demo = setTimeout(() => start(0), 4200); } }, { threshold: .55 });
    seen.observe(root);
  }
})();

/* ---------- pinyin sheets ---------- */
(() => {
  const cells = $$('.cell'), say = $('#sayit'), keys = $$('.keys button');
  keys.forEach((b) => b.addEventListener('click', () => {
    keys.forEach((o) => o.setAttribute('aria-pressed', String(o === b)));
    const state = Sheets.state(b.dataset.p);
    cells.forEach((c, i) => { c.classList.toggle('on', state[i].on); $('span', c).innerHTML = state[i].label; });
    say.textContent = b.dataset.say;
  }));
})();

/* ---------- vault pictures ---------- */
(() => {
  const box = $('#vpics'), keys = $$('.vsw button', box);
  keys.forEach((b) => b.addEventListener('click', () => {
    box.dataset.show = b.dataset.show;
    keys.forEach((o) => o.setAttribute('aria-pressed', String(o === b)));
  }));
})();

/* ---------- tools ---------- */
(() => {
  const tabs = $$('.tab');
  const open = (tab, focus) => {
    tabs.forEach((o) => { const on = o === tab; o.setAttribute('aria-expanded', String(on)); $('#' + o.getAttribute('aria-controls')).hidden = !on; });
    if (focus) tab.focus();
  };
  tabs.forEach((tab, i) => {
    tab.addEventListener('click', () => {
      const y = tab.getBoundingClientRect().top;
      open(tab);
      // On phones the picture above closes; keep the tapped row where the finger is.
      scrollBy({ top: tab.getBoundingClientRect().top - y, behavior: 'instant' });
    });
    tab.addEventListener('keydown', (e) => {
      const d = e.key === 'ArrowDown' ? 1 : e.key === 'ArrowUp' ? -1 : 0;
      if (d) { e.preventDefault(); open(tabs[(i + d + tabs.length) % tabs.length], true); }
    });
  });
  const win = $('#snap-screen i'), name = $('#snap-name'), presets = $$('#presets button');
  const snap = (b) => { presets.forEach((o) => o.setAttribute('aria-pressed', String(o === b))); win.style.cssText = b.dataset.box; name.textContent = b.getAttribute('aria-label'); };
  presets.forEach((b) => { b.addEventListener('click', () => snap(b)); b.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') snap(b); }); });
})();
