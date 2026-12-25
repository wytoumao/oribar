// Uses the built site like a visitor would, with real mouse, touch and key events in Chrome, and
// runs a shorter check in WebKit, the engine of Safari.
//   node browser-test.mjs                    everything, both languages (about 25 seconds)
//   node browser-test.mjs en launcher        one part
//   SITE=https://oribar.bolab.dev node browser-test.mjs    the live site
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';
import { launch, serve, sleep } from './chrome.mjs';

const R = createRequire(import.meta.url)('./src/release.js');
const EXPECT = {
  zh: {
    path: '/', lang: 'zh-Hans', type: 'suoping', app: 'Lock Screen', file: '锁屏壁纸.png', ran: /装好以后/, get: 'xz', start: 'wyy', firstFile: '五一游玩计划.md', cannotOpen: /打不开/,
    corner: '右下角', copied: /已复制|手动/, otherPath: '/en/', otherLang: 'en',
  },
  en: {
    path: '/en/', lang: 'en', type: 'lock', app: 'Lock Screen', file: 'Locksmith receipt.pdf', ran: /In the app/, get: 'left', start: 'vsc', firstFile: 'vsc-settings-backup.json', cannotOpen: /can’t open/,
    corner: 'Bottom Right', copied: /Copied|select/, otherPath: '/', otherLang: 'zh-Hans',
  },
};
const PARTS = ['page', 'launcher', 'webkit', 'tour', 'quiet', 'late', 'phone']; // longest first
// Scripts may run before the styles are there (WebKit does that) or long after the first paint.
const DELAYS = { webkit: { '.css': 600 }, late: { '.js': 2500 } };

if (process.argv.length < 4) {
  // Each part gets its own browser: tabs in the background would have their timers slowed down.
  const jobs = PARTS.filter((part) => part !== 'late' || !process.env.SITE).flatMap((part) => Object.keys(EXPECT).map((lang) => [lang, part]));
  let failed = 0;
  const next = async () => {
    for (let job = jobs.shift(); job; job = jobs.shift()) {
      const child = spawn(process.execPath, [fileURLToPath(import.meta.url), ...job], { stdio: ['ignore', 'pipe', 'inherit'] });
      let text = '';
      child.stdout.on('data', (d) => { text += d; });
      const code = await new Promise((done) => child.on('close', done));
      if (code) failed++;
      console.log(code ? text.trim() : text.trim().split('\n').at(-1));
    }
  };
  await Promise.all([next(), next(), next(), next()]);
  console.log(failed ? `browser-test: ${failed} part(s) FAILED` : 'browser-test: all passed');
  process.exit(failed ? 1 : 0);
}

const [lang, part] = process.argv.slice(2), X = EXPECT[lang], began = Date.now();
const local = process.env.SITE ? null : await serve(fileURLToPath(new URL('dist', import.meta.url)), DELAYS[part]);
const site = process.env.SITE || local.url, chrome = part === 'webkit' ? null : await launch();
let bad = 0;
const ok = (good, what, saw) => { if (!good) bad++; console.log(`${good ? 'ok  ' : 'FAIL'} ${lang} ${part}: ${what}${good ? '' : ' -> ' + JSON.stringify(saw)}`); };
const finish = async () => { await chrome?.close(); local?.close(); console.log(`${lang} ${part}: ${bad ? bad + ' FAILED' : 'passed'} in ${((Date.now() - began) / 1000).toFixed(1)} s`); process.exit(bad ? 1 : 0); };
setTimeout(() => { ok(false, 'took longer than 45 s'); finish(); }, 45000).unref();

const first = `document.querySelector('.row[aria-selected=true] b')?.textContent`, toast = `document.querySelector('#lb-toast.on')?.textContent`;
const value = (id, expression) => `document.querySelector(${JSON.stringify(id)}).${expression}`;
// The green trail behind the bird only shows once the sheet is folded.
const trail = `document.querySelector('.fold .move > path')?.getAttribute('opacity')`;

const parts = {
  async launcher() {
    const p = await chrome.page(site + X.path);
    ok(await p.run('document.documentElement.lang') === X.lang, 'the page says which language it is in');
    ok(await p.run(trail) === '0.000', 'it starts with a flat sheet', await p.run(trail));
    await sleep(4300);
    ok(await p.run(trail) === '1.000', 'the sheet folds into the bird', await p.run(trail));
    await p.key(' ', 'Space', 32, 1);
    ok(await p.run('document.activeElement.id') === 'q', '⌥Space focuses the search field');
    await sleep(700);
    await p.type(X.type);
    ok(await p.run(first) === X.app, `typing ${X.type} finds ${X.app}`, await p.run(first));
    await p.key('ArrowDown', 'ArrowDown', 40);
    ok(await p.run(first) === X.file, '↓ selects the next result', await p.run(first));
    await p.key('ArrowUp', 'ArrowUp', 38);
    await p.key('Enter', 'Enter', 13);
    ok(X.ran.test(await p.run(toast)), '↵ says what the app would do', await p.run(toast));
    await p.key('Escape', 'Escape', 27);
    ok(await p.run(`${value('#q', 'value')} === '' && !!document.querySelector('.empty')`), 'Esc clears the field');
    await p.key('Escape', 'Escape', 27);
    ok(await p.run('document.activeElement.id') !== 'q', 'Esc again leaves the field');
    await p.click('.try button[data-q="128*6.5"]');
    await p.key('Enter', 'Enter', 13);
    await sleep(100);
    ok(await p.run(first) === '832' && /832/.test(await p.run(toast)), 'a sum shows its result and ↵ copies it', await p.run(toast));
    await p.click(`.seg button[data-first=doc]`);
    await p.click(`.try button[data-q="${X.start}"]`);
    ok(await p.run(first) === X.firstFile, 'the switch puts files first', await p.run(first));
    await p.click('.seg button[data-first=app]');
    await p.click('.row[data-i="1"]', 2);
    ok(X.cannotOpen.test(await p.run(toast)), 'a double click opens a row', await p.run(toast));
    ok(p.errors.length === 0, 'no script, loading or policy errors', p.errors);
  },

  async page() {
    const p = await chrome.page(site + X.path + '#still');
    await p.click('.keys button[data-p=wyyyl]');
    ok(await p.run(`document.querySelectorAll('.cell.on').length`) === 5, 'wyyyl turns all five sheets');

    const below = () => p.run(`document.querySelector('#network').getBoundingClientRect().top + scrollY`);
    for (const width of [1440, 1000]) {
      await p.resize(width);
      const closed = [], moved = [], y = await below();
      for (const id of await p.run(`[...document.querySelectorAll('.tab')].map((t) => t.id.slice(4))`)) {
        await p.click('#tab-' + id);
        if (!await p.run(`!document.querySelector('#pane-${id}').hidden && document.querySelectorAll('.pane:not([hidden])').length === 1`)) closed.push(id);
        if (Math.abs(await below() - y) >= 1) moved.push([id, await below() - y]);
      }
      ok(closed.length === 0, `every tool opens its own picture (${width} px)`, closed);
      ok(moved.length === 0, `changing the tool does not move the page below (${width} px)`, moved);
    }
    await p.resize(1440);
    await p.click('#presets button:nth-child(8)');
    ok(await p.run(value('#snap-name', 'textContent')) === X.corner, 'a layout button moves the window', await p.run(value('#snap-name', 'textContent')));
    await p.click('.vsw button[data-show=locked]');
    ok(await p.run(value('#vpics', 'dataset.show')) === 'locked', 'the vault can be shown locked');
    await p.click('.code button');
    ok(X.copied.test(await p.run(value('.code button', 'textContent'))), 'the copy button answers', await p.run(value('.code button', 'textContent')));

    // The links keep their addresses, but nothing is really downloaded or opened here.
    await p.run(`window.went = []; addEventListener('click', (e) => { const a = e.target.closest('a[data-dmg], a[target]'); if (a) { e.preventDefault(); went.push(a.href + ' ' + a.target); } }, true); 1`);
    await p.click('.hero a[data-dmg]');
    ok((await p.run('went[0]')) === `${R.dmg} `, 'the download button points at the DMG', await p.run('went'));
    await sleep(1800);
    const steps = await p.run(`document.querySelector('.steps').getBoundingClientRect().top`);
    ok(steps > 0 && steps < 700, 'after a download the install steps come into view', steps);
    await p.click('.bar nav a[href="#vault"]');
    await sleep(900);
    const heading = await p.run(`document.querySelector('.vault h2').getBoundingClientRect().top`);
    ok(heading > 68 && heading < 420, 'a menu link brings its heading into view', heading);

    const wide = [];
    for (const width of [1440, 1180, 1024, 820, 700]) { await p.resize(width); await sleep(60); const w = await p.run('document.documentElement.scrollWidth'); if (w > width) wide.push([width, w]); }
    ok(wide.length === 0, 'no sideways scrolling from 700 to 1440 px', wide);
    ok(p.errors.length === 0, 'no script, loading or policy errors', p.errors);
    const outside = p.requests.filter((u) => !u.startsWith(site) && !u.startsWith('data:'));
    ok(outside.length === 0, 'nothing is loaded from anywhere else', outside);

    const other = await p.run(`fetch(${JSON.stringify(X.otherPath)}).then((r) => r.status, () => 'blocked')`);
    ok(other === 'blocked', 'the page may not send requests of its own', other);
    const q = await chrome.page(site + X.path + 'no-such-page');
    ok(await q.run(`document.querySelector('h1')?.textContent && document.querySelector('a').getAttribute('href')`) === X.path, 'a wrong address gets the 404 page in the same language', await q.run('document.title'));
  },

  async tour() {
    const p = await chrome.page(site + X.path);
    await p.run(`document.querySelector('#launcher').scrollIntoView({ block: 'center', behavior: 'instant' })`);
    ok(await p.run(value('#q', 'value')) === X.start, `it starts with ${X.start}`, await p.run(value('#q', 'value')));
    await sleep(5400);
    ok(await p.run(value('#q', 'value')) === '128*6.5', 'left alone, the launcher types an example', await p.run(value('#q', 'value')));
    await p.click('.row[data-i="1"]');
    await sleep(3600);
    ok(await p.run(value('#q', 'value')) === '128*6.5', 'a click stops it', await p.run(value('#q', 'value')));
  },

  async phone() {
    const p = await chrome.page(site + X.path + '#still', { width: 390, height: 844, phone: true });
    const wide = [];
    const broken = [];
    for (const width of [390, 360, 320]) {
      await p.resize(width);
      await sleep(80);
      const w = await p.run('document.documentElement.scrollWidth');
      if (w > width) wide.push([width, w]);
      broken.push(...await p.run(`[...document.querySelectorAll('.bar a, .bar b, .bar span')].filter((e) => e.offsetParent).filter((e) => { const r = document.createRange(); r.selectNodeContents(e); const tops = [...r.getClientRects()].filter((c) => c.width).map((c) => c.top + c.height / 2); return Math.max(...tops) - Math.min(...tops) > 12; }).map((e) => ${width} + ' ' + e.textContent)`));
    }
    await p.resize(390);
    ok(wide.length === 0, 'no sideways scrolling from 320 to 390 px', wide);
    ok(broken.length === 0, 'nothing in the top bar breaks into two lines', broken);
    ok(await p.run(`[...document.querySelectorAll('[data-dmg]')].filter((a) => a.offsetParent && !a.closest('#install')).length`) === 0, 'a phone is not offered the Mac download up front');
    ok(await p.run(`!!document.querySelector('.top a[lang="${X.otherLang}"]').offsetParent`), 'the other language is one tap away');
    await p.click('.try button[data-q="128*6.5"]');
    ok(await p.run(first) === '832' && await p.run('document.activeElement.id') !== 'q', 'an example works without opening the keyboard');
    await p.click('#tab-ocr');
    const top = await p.run(`document.querySelector('#tab-ocr').getBoundingClientRect().top`);
    ok(top >= 0 && top < 780, 'the tapped tool stays on screen', top);
    await p.click('.hero .on-phone');
    ok(X.copied.test(await p.run(value('.hero .on-phone', 'textContent'))), 'the copy link button answers', await p.run(value('.hero .on-phone', 'textContent')));
    ok(await p.run(value('.hero .on-phone', 'dataset.copy')) === R.site + X.path, 'and it copies this page', await p.run(value('.hero .on-phone', 'dataset.copy')));
    ok(p.errors.length === 0, 'no errors', p.errors);
  },

  async webkit() {
    const { result: r, problems } = await inWebKit(`
      const trail = () => ${trail}, wait = (ms) => new Promise((done) => setTimeout(done, ms)), start = trail();
      await wait(4300);
      const q = document.querySelector('#q');
      q.value = ${JSON.stringify(X.type)};
      q.dispatchEvent(new Event('input', { bubbles: true }));
      document.querySelector('.keys button[data-p=wyyyl]').click();
      return { start, end: trail(), found: ${first}, sheets: document.querySelectorAll('.cell.on').length, wide: document.documentElement.scrollWidth - document.documentElement.clientWidth, fonts: [...document.fonts].map((f) => f.status).join() };`);
    ok(r.start === '0.000' && r.end === '1.000', 'the sheet starts flat and folds into the bird', r);
    ok(r.found === X.app, `typing ${X.type} finds ${X.app}`, r);
    ok(r.sheets === 5, 'wyyyl turns all five sheets', r);
    ok(r.wide <= 0 && r.fonts === 'loaded,loaded', 'the layout fits and the fonts are there', r);
    ok(problems.length === 0, 'no script, loading or policy errors', problems);
  },

  async late() {
    const p = await chrome.page(site + X.path, { wait: false });
    await sleep(2200);
    ok(await p.run(`getComputedStyle(document.querySelector('.fold .still')).visibility`) === 'visible', 'the bird shows up when the script is slow');
    await sleep(900);
    ok(await p.run(trail) === '1.000', 'and the late script leaves it folded', await p.run(trail));
  },

  async quiet() {
    const p = await chrome.page(site + X.path, { reduced: true });
    ok(await p.run(trail) === '1.000', 'with reduced motion the bird is there at once', await p.run(trail));
    await sleep(5000);
    ok(await p.run(value('#q', 'value')) === X.start, 'with reduced motion nothing types by itself');
    const n = await chrome.page(site + X.path, { scripts: false });
    await sleep(1300);
    ok(await n.run(`getComputedStyle(document.querySelector('.fold .still')).visibility === 'visible' && document.querySelectorAll('.row').length > 3 && document.querySelectorAll('.cell.on').length === 3`), 'without scripts everything is still there to read');
  },
};

/** Runs the code in WebKit once the page has loaded: { result, problems }. */
async function inWebKit(code) {
  const swift = spawn('swift', [fileURLToPath(new URL('webkit.swift', import.meta.url)), site + X.path], { stdio: ['pipe', 'pipe', 'inherit'] });
  let text = '';
  swift.stdout.on('data', (d) => { text += d; });
  swift.stdin.end(code);
  await new Promise((done) => swift.on('close', done));
  return JSON.parse(text);
}

try { await parts[part](); } catch (e) { ok(false, 'crashed', String(e)); }
await finish();
