// Checks the launcher logic and the built pages. Run: node build.mjs && node --test test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const Core = require('./src/core.js'), Sheets = require('./src/sheets.js'), R = require('./src/release.js'), { TOOLS, FRAMES } = require('./src/tools.js');
const LANGS = { zh: require('./src/zh.js'), en: require('./src/en.js') };
const DATA = { zh: Core.prepare(structuredClone(LANGS.zh.launcher)), en: Core.prepare(structuredClone(LANGS.en.launcher)) };
const dist = (f) => new URL('dist/' + f, import.meta.url);
const PAGES = { zh: readFileSync(dist('index.html'), 'utf8'), en: readFileSync(dist('en/index.html'), 'utf8') };
const scriptOf = (html) => readFileSync(dist(html.match(/<script src="\/([^"]+)"/)[1]), 'utf8');

const song = '网易云音乐', readings = Core.tokenize(song, 'wang yi yun yin yue/le');
const hit = (q, title = song, tokens = readings) => { const m = Core.match(q, title, tokens); return m && [...title].filter((_, i) => m.hit.includes(i)).join(''); };
const first = (lang, q) => Core.search(q, DATA[lang], false)[0].title;

test('pinyin: initials, full, middle, mixed, second reading', () => {
  assert.equal(hit('wyy'), '网易云');
  assert.equal(hit('wangyiyun'), '网易云');
  assert.equal(hit('yinyue'), '音乐');
  assert.equal(hit('网易y'), '网易云');
  assert.equal(hit('wyyyl'), song);
  assert.equal(hit('wyyyy'), song);
  assert.equal(hit('xyz'), null);
  for (const [title, pinyin, queries] of [['重庆', 'chong/zhong qing', ['cq', 'zq', 'chongqing']], ['银行', 'yin hang/xing', ['yh', 'yx']]]) {
    for (const q of queries) assert.equal(hit(q, title, Core.tokenize(title, pinyin)), title, q);
  }
});

test('the sheets show the matched letters with tone marks', () => {
  const label = (q) => Sheets.state(q).map((s) => (s.on ? s.label : '-')).join(' ');
  assert.equal(label('wyy'), '<i>w</i>ǎng <i>y</i>ì <i>y</i>ún - -');
  assert.equal(label('wyyyl'), '<i>w</i>ǎng <i>y</i>ì <i>y</i>ún <i>y</i>īn <i>l</i>è');
  assert.equal(label('yinyue'), '- - - <i>yīn</i> <i>yuè</i>');
});

test('amounts in Chinese capitals', () => {
  for (const [n, text] of [[832, '捌佰叁拾贰元整'], [100.05, '壹佰元零伍分'], [10004, '壹万零肆元整'], [1e8, '壹亿元整'], [0.5, '伍角整'], [0, '零元整'], [1020.3, '壹仟零贰拾元叁角整']]) assert.equal(Core.rmb(n), text, String(n));
});

test('sums', () => {
  for (const [q, text] of [['128*6.5', '832'], ['1+2*3', '7'], ['(1+2)*3', '9'], ['2^10', '1,024'], ['10%3', '1'], ['200*15%', '30'], ['0.1+0.2', '0.3']]) assert.equal(Core.calculate(q)?.text, text, q);
  for (const q of ['wyy', '128', '1/0', '(1+2', 'alert(1)']) assert.equal(Core.calculate(q), null, q);
});

test('every example button finds what it promises', () => {
  const want = {
    zh: { wyy: song, '128*6.5': '832', suoping: 'Lock Screen', zuobanping: 'Left Half', xz: `下载 Oribar ${R.version}` },
    en: { vsc: 'Visual Studio Code', wyy: song, '128*6.5': '832', lock: 'Lock Screen', left: 'Left Half' },
  };
  for (const [lang, L] of Object.entries(LANGS)) {
    assert.deepEqual(L.chips.map(([q]) => q).sort(), Object.keys(want[lang]).sort());
    for (const [q, title] of Object.entries(want[lang])) assert.equal(first(lang, q), title, `${lang} ${q}`);
    for (const q of L.ui.tour) assert.ok(q in want[lang], `${lang} tour ${q}`);
  }
  assert.equal(first('en', 'download'), `Download Oribar ${R.version}`);
});

test('typed text is escaped', () => {
  const rows = Core.search('<img src=x onerror=alert(1)>{name}', DATA.zh, false), t = DATA.zh.t;
  assert.doesNotMatch(Core.listHTML(rows, 0, t) + Core.previewHTML(rows[0], t), /<img src=x/);
});

test('both languages say the same things', () => {
  const shape = (v) => (Array.isArray(v) ? v.map(shape) : v && typeof v === 'object' ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, shape(v[k])])) : typeof v);
  for (const part of ['page', 'ui', 'vault', 'network', 'steps', 'log', 'tools', 'layouts', 'spellings']) assert.deepEqual(shape(LANGS.en[part]), shape(LANGS.zh[part]), part);
  assert.deepEqual(LANGS.en.log.map((l) => l.slice(0, 2)), LANGS.zh.log.map((l) => l.slice(0, 2)));
  assert.deepEqual(LANGS.en.spellings.map((s) => s[0]), LANGS.zh.spellings.map((s) => s[0]));
  for (const L of Object.values(LANGS)) {
    assert.deepEqual(Object.keys(L.tools), TOOLS.map((t) => t.id));
    assert.equal(L.layouts.length, FRAMES.length);
    assert.equal(L.log[0][0], R.version, 'the newest entry is the version on offer');
  }
});

test('the English page has no stray Chinese', () => {
  const known = ['网易云音乐', '五一游玩计划.md', '银行', '重庆', '网易', '折羽', '中文', '羽', '乐', ...song];
  const left = known.reduce((s, w) => s.replaceAll(w, ''), PAGES.en).match(/[㐀-鿿]+/g);
  assert.equal(left, null);
});

test('links, anchors and pictures all lead somewhere', () => {
  for (const [lang, html] of Object.entries(PAGES)) {
    const script = scriptOf(html), ids = new Set([...html.matchAll(/\bid="([^"]+)"/g)].map((m) => m[1]));
    for (const [, id] of html.matchAll(/href="#([^"]+)"/g)) assert.ok(ids.has(id), `${lang} #${id}`);
    for (const [, id] of script.matchAll(/"(?:icon|url)":"#?([a-z]+)"/g)) assert.ok(ids.has(id) || ids.has('i-' + id), `${lang} ${id} in the launcher`);
    for (const [, path] of html.matchAll(/(?:src|href)="(\/[^"]*)"/g)) assert.ok(existsSync(dist(path.endsWith('/') ? path.slice(1) + 'index.html' : path.slice(1))), `${lang} ${path}`);
    const images = [...script.matchAll(/"image":"\/?([^"]+)"/g)].map((m) => m[1]);
    assert.ok(images.length > 0);
    for (const path of images) assert.ok(existsSync(dist(path)), `${lang} ${path}`);
    for (const [, path] of html.matchAll(new RegExp(`"${R.site}(/[^"]*)"`, 'g'))) assert.ok(existsSync(dist(path.endsWith('/') ? path.slice(1) + 'index.html' : path.slice(1))), `${lang} ${path}`);
    for (const [, url] of html.matchAll(/href="(https:[^"]+)"/g)) assert.ok([R.repo, R.site].some((s) => url.startsWith(s)), `${lang} ${url}`);
    for (const [tag] of html.matchAll(/<img\b[^>]*>/g)) assert.match(tag, /alt="[^"]{8,}"|class="ppic"/, tag);
  }
});

test('the pages run their own script file and nothing else', () => {
  assert.match(readFileSync(dist('_headers'), 'utf8'), /default-src 'none'; script-src 'self';/);
  for (const html of Object.values(PAGES)) {
    const scripts = [...html.matchAll(/<script\b([^>]*)>(.*?)<\/script>/gs)];
    assert.equal(scripts.length, 1);
    assert.match(scripts[0][1], /^ src="\/assets\/\w+\.[0-9a-f]{10}\.js" defer$/);
    assert.equal(scripts[0][2], '');
    assert.doesNotMatch(html, /\son\w+="|javascript:/);
  }
});

test('nothing private or unfinished is on the site', () => {
  for (const f of readdirSync(dist(''), { recursive: true }).filter((n) => /\.(html|css|js|txt|xml|svg)$|_headers$/.test(n) && !n.startsWith('licenses'))) {
    const text = readFileSync(dist(f), 'utf8');
    assert.doesNotMatch(text, /\/Users\/|\{\{|<!--|\/\*(CSS|JS|FONTS|GLYPH)\*\/|undefined|\[object/, f);
    assert.deepEqual([...text.matchAll(/[\w.]+@[\w-]+\.[a-z]{2,}/g)].map((m) => m[0]), [], f);
  }
});
