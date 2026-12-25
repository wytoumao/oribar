// The logic of the launcher on the page. No DOM in here, so build.mjs can pre-render with it and
// test.mjs can check it. The matcher follows Sources/OribarCore/PinyinEngine.swift, the amounts
// follow ChineseCurrencyFormatter in Sources/OribarExtensions/CalculatorEngine.swift.
const Core = (() => {
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
  /** fill('Copied {x}', { x: '832' }) -> 'Copied 832' */
  const fill = (text, words) => text.replace(/\{(\w+)\}/g, (_, k) => words[k]);
  const isHanzi = (c) => /[㐀-鿿]/.test(c);
  const isSep = (c) => /[\s\-_.,，。、：:()（）[\]]/.test(c);

  /** "网易云音乐" + "wang yi yun yin yue/le" -> one token per character with its readings. */
  function tokenize(title, pinyin) {
    const syllables = (pinyin || '').split(' ').filter(Boolean);
    let i = 0;
    return [...title].map((ch) => {
      if (!isHanzi(ch)) return { ch, lit: ch.toLowerCase(), hanzi: false, readings: [] };
      const readings = (syllables[i++] || '').split('/').filter(Boolean).sort((a, b) => b.length - a.length);
      return { ch, lit: ch, hanzi: true, readings };
    });
  }

  function matchFrom(start, tokens, q) {
    const failed = new Set();
    const go = (t, i) => {
      if (i === q.length) return { hit: [], used: {}, full: 0, initial: 0, literal: 0 };
      if (t >= tokens.length) return null;
      const key = t * 1000 + i;
      if (failed.has(key)) return null;
      const tok = tokens[t];
      // `used` remembers which reading a character matched with, and how many letters of it.
      const take = (n, kind, py) => {
        const tail = go(t + 1, i + n);
        return tail && { ...tail, hit: [t, ...tail.hit], used: py ? { ...tail.used, [t]: { n, py } } : tail.used, [kind]: tail[kind] + 1 };
      };
      if (!tok.hanzi && isSep(tok.ch) && i > 0) {
        const skipped = go(t + 1, i);
        if (skipped) return skipped;
      }
      if (q.startsWith(tok.lit, i)) {
        const r = tok.hanzi ? take(tok.lit.length, 'literal') : (() => {
          const tail = go(t + 1, i + tok.lit.length);
          return tail && { ...tail, hit: [t, ...tail.hit] };
        })();
        if (r) return r;
      }
      for (const py of tok.readings) {
        if (q.startsWith(py, i)) { const r = take(py.length, 'full', py); if (r) return r; }
        if (py[1] === 'h' && q.startsWith(py.slice(0, 2), i)) { const r = take(2, 'initial', py); if (r) return r; }
        if (q[i] === py[0]) { const r = take(1, 'initial', py); if (r) return r; }
        const rest = q.length - i;
        if (rest >= 2 && rest < py.length && py.startsWith(q.slice(i))) return { hit: [t], used: { [t]: { n: rest, py } }, full: 0, initial: 1, literal: 0 };
      }
      failed.add(key);
      return null;
    };
    return go(start, 0);
  }

  /** Returns { score, hit: [character indexes], used } or null. */
  function match(query, title, tokens) {
    const raw = query.trim().toLowerCase();
    if (!raw) return null;
    const low = title.toLowerCase();
    const at = low.indexOf(raw);
    const span = (from, n) => Array.from({ length: n }, (_, k) => from + k);
    if (at >= 0) return { score: low === raw ? 1000 : at === 0 ? 920 : 800, hit: span(at, raw.length), used: {} };
    const q = raw.replace(/ /g, '');
    let best = null;
    tokens.forEach((tok, s) => {
      if (tok.lit[0] !== q[0] && !tok.readings.some((r) => r[0] === q[0])) return;
      const m = matchFrom(s, tokens, q);
      if (!m || !m.hit.length) return;
      const front = s === 0;
      let score = front ? 720 : 630;
      if (m.literal && (m.full || m.initial)) score = front ? 760 : 680;
      else if (m.full && !m.initial) score = front ? 740 : 650;
      else if (m.initial && !m.full) score = front ? 700 : 610;
      score += (m.hit.length / Math.max(1, tokens.length)) * 40;
      if (!best || score > best.score) best = { score, hit: m.hit, used: m.used };
    });
    if (best) return best;
    // Initials of an English name: "sset" does not match "System Settings", "ss" does.
    const starts = [...title].flatMap((c, i, a) => (/[a-z0-9]/i.test(c) && (i === 0 || !/[a-z0-9]/i.test(a[i - 1]) || (/[A-Z]/.test(c) && /[a-z]/.test(a[i - 1])))) ? [i] : []);
    const joined = starts.map((i) => low[i]).join('');
    const j = joined.indexOf(q);
    return q.length > 1 && j >= 0 ? { score: 600, hit: starts.slice(j, j + q.length), used: {} } : null;
  }

  // ---- calculator ----
  function calculate(text) {
    const src = text.replace(/[×x]/gi, '*').replace(/÷/g, '/').replace(/[,，\s=]/g, '');
    if (!/^[\d.+\-*/%^()]+$/.test(src) || !/\d/.test(src) || !/\d.*[+\-*/%^]/.test(src)) return null;
    let i = 0;
    const eat = (c) => src[i] === c && (i++, true);
    const atom = () => {
      if (eat('(')) { const v = sum(); if (!eat(')')) throw 0; return v; }
      const m = /^\d*\.?\d+|^\d+\.?/.exec(src.slice(i));
      if (!m) throw 0;
      i += m[0].length;
      return parseFloat(m[0]);
    };
    const post = () => { let v = atom(); while (src[i] === '%' && !/[\d.(]/.test(src[i + 1] || '')) { i++; v /= 100; } return v; };
    const power = () => { const v = post(); return eat('^') ? v ** unary() : v; };
    const unary = () => (eat('-') ? -unary() : eat('+') ? unary() : power());
    const product = () => { let v = unary(); for (;;) { if (eat('*')) v *= unary(); else if (eat('/')) v /= unary(); else if (eat('%')) v %= unary(); else return v; } };
    const sum = () => { let v = product(); for (;;) { if (eat('+')) v += product(); else if (eat('-')) v -= product(); else return v; } };
    try {
      const v = sum();
      if (i !== src.length || !Number.isFinite(v)) return null;
      return { value: v, text: format(v), expression: text.trim().replace(/=\s*$/, '') };
    } catch { return null; }
  }
  const format = (v) => (+v.toFixed(8)).toLocaleString('en-US', { maximumFractionDigits: 8 });

  const DIGITS = '零壹贰叁肆伍陆柒捌玖';
  /** 832 -> 捌佰叁拾贰元整 */
  function rmb(value) {
    const cents = Math.round(Math.abs(value) * 100);
    if (!Number.isSafeInteger(cents)) return '';
    if (cents === 0) return '零元整';
    const yuan = Math.floor(cents / 100), jiao = Math.floor(cents / 10) % 10, fen = cents % 10;
    let out = value < 0 ? '负' : '';
    if (yuan > 0) {
      const ds = String(yuan);
      let zero = false, any = false;
      [...ds].forEach((d, k) => {
        const pos = ds.length - 1 - k;
        if (d === '0') zero = true;
        else { if (zero) { out += '零'; zero = false; } out += DIGITS[d] + ['', '拾', '佰', '仟'][pos % 4]; any = true; }
        if (pos % 4 === 0) { out += pos === 0 ? '元' : any ? ['', '万', '亿', '兆'][pos / 4] : ''; any = false; }
      });
    }
    if (!jiao && !fen) return out + '整';
    if (!fen) return out + DIGITS[jiao] + '角整';
    return out + (jiao ? DIGITS[jiao] + '角' : yuan ? '零' : '') + DIGITS[fen] + '分';
  }

  // ---- search ----
  function search(query, data, filesFirst) {
    const q = query.trim();
    if (!q) return [];
    const found = [];
    const calc = calculate(q);
    if (calc) {
      const cn = rmb(calc.value);
      found.push({ id: 'calc', kind: 'calc', group: 'app', score: 970, title: calc.text, sub: `= ${calc.expression} · ${cn}`, hit: [], calc: { ...calc, cn } });
    }
    for (const it of data.items) {
      let m = null;
      for (const k of it.keys || []) {
        if (k === q.toLowerCase()) m = { score: 950, hit: [] };
        else if (!m && k.startsWith(q.toLowerCase()) && q.length > 1) m = { score: 880, hit: [] };
      }
      m = m || match(q, it.title, it.tokens);
      if (!m && it.alt) { const a = match(q, it.alt, it.altTokens); if (a) m = { score: a.score * 0.9, hit: [] }; }
      if (m) found.push({ ...it, score: m.score + (it.boost || 0), hit: m.hit });
    }
    const top = (group, n) => found.filter((r) => r.group === group).sort((a, b) => b.score - a.score).slice(0, n);
    const apps = top('app', 5), docs = top('doc', 3);
    const web = data.web.map((w) => ({ id: 'web-' + w.name, kind: 'web', group: 'web', title: fill(data.t.searchWith, { name: w.name, q }), sub: w.url + encodeURIComponent(q), hit: [], url: w.url + encodeURIComponent(q) }));
    return filesFirst ? [...docs, ...apps, ...web] : [...apps, ...docs, ...web];
  }

  // ---- markup ----
  const mark = (title, hit) => {
    const on = new Set(hit);
    let out = '', open = false;
    [...title].forEach((c, i) => {
      if (on.has(i) !== open) { out += open ? '</mark>' : '<mark>'; open = !open; }
      out += esc(c);
    });
    return out + (open ? '</mark>' : '');
  };
  const icon = (id) => `<svg class="i" aria-hidden="true"><use href="#i-${id}"/></svg>`;
  const tile = (it, big) => {
    const cls = big ? 'tile big' : 'tile';
    if (it.kind === 'site') return `<span class="${cls} brand">${icon('bird')}</span>`;
    if (it.icon) return `<span class="${cls} ${it.tone || 'sky'}">${icon(it.icon)}</span>`;
    return `<span class="${cls} ${it.tone || 'sky'}">${esc(it.glyph || it.title[0])}</span>`;
  };

  function listHTML(rows, selected, t) {
    let group = '', out = '';
    rows.forEach((r, i) => {
      if (r.group !== group) { group = r.group; out += `<div class="sect" role="presentation">${t.groups[group]}</div>`; }
      const it = r.kind === 'calc' ? { ...r, icon: 'equal', tone: 'amber' } : r.kind === 'web' ? { ...r, icon: 'search', tone: 'amber' } : r;
      out += `<div class="row" role="option" id="r${i}" data-i="${i}" aria-selected="${i === selected}">${tile(it)}<span class="tx"><b>${mark(r.title, r.hit)}</b><small>${esc(r.sub)}</small></span></div>`;
    });
    return out;
  }

  function previewHTML(r, t) {
    if (!r) return '';
    if (r.kind === 'calc') {
      return `<div class="pcard"><small>${esc(r.calc.expression)}</small><strong>${esc(r.calc.text)}</strong></div>
<div class="plabel">${t.uppercase}</div><div class="pline"><span>${r.calc.cn}</span></div>`;
    }
    if (r.kind === 'web') return `<div class="pmid">${tile({ icon: 'search', tone: 'amber' }, true)}<b>${esc(r.title)}</b><small>${esc(r.url)}</small></div>`;
    if (r.kind === 'window') {
      const [x, y, w, h] = r.frame;
      return `<div class="pmid"><span class="screen"><i style="left:${x * 100}%;top:${y * 100}%;width:${w * 100}%;height:${h * 100}%"></i></span><b>${esc(r.title)}</b><small>${esc(r.sub)}</small></div>`;
    }
    const rows = (r.meta || []).map(([k, v]) => `<div><dt>${esc(k)}</dt><dd>${esc(v)}</dd></div>`).join('');
    const pic = r.image ? `<img class="ppic" src="${r.image}" alt="" width="280" height="175">` : tile(r, true);
    return `<div class="pmid">${pic}<b>${esc(r.title)}</b><small>${esc(r.about || '')}</small></div>${rows ? `<dl>${rows}</dl>` : ''}`;
  }

  function dockHTML(r, t) {
    if (!r) return '';
    const acts = t.actions[r.kind] || [];
    return acts.map(([id, ic, label], i) => `<button type="button" class="act" data-act="${id}"${i === 0 ? ' data-main' : ''}>${icon(ic)}<span>${label}</span></button>`).join('');
  }

  function prepare(data) {
    data.items.forEach((it) => {
      it.tokens = tokenize(it.title, it.py);
      if (it.alt) it.altTokens = tokenize(it.alt, it.altPy);
    });
    return data;
  }

  return { esc, fill, tokenize, match, calculate, rmb, search, listHTML, previewHTML, dockHTML, prepare };
})();
if (typeof module !== 'undefined') module.exports = Core;
