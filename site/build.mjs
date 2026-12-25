// Builds dist/: Chinese at /, English at /en/, a 404 page for each, and assets/ with the styles,
// scripts and pictures. Those carry a hash in their name, so browsers can keep them for good.
//   node build.mjs           build
//   node build.mjs --chars   write down which characters the heading fonts need, then run fonts.py
import { mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { createHash } from 'node:crypto';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const at = (path) => new URL(path, import.meta.url);
const read = (path) => readFileSync(at(path), 'utf8');
const sha = (data, encoding) => createHash('sha256').update(data).digest(encoding);
const fail = (message) => { console.error('build: ' + message); process.exit(1); };

const R = require('./src/release.js'), Core = require('./src/core.js'), Sheets = require('./src/sheets.js');
const facets = require('./src/facets.js'), { toolsHTML } = require('./src/tools.js');
const LANGS = [require('./src/zh.js'), require('./src/en.js')];

/** Puts words into {{names}} and markup into <!--NAMES-->. Text without tags is escaped. */
function fill(template, words, lists, name) {
  const used = new Set();
  const out = template
    .replace(/<!--([A-Z]+)-->/g, (_, k) => lists[k] ?? fail(`${name}: nothing for <!--${k}-->`))
    .replace(/\{\{(\w+)\}\}/g, (_, k) => {
      used.add(k);
      const v = words[k] ?? fail(`${name}: nothing for {{${k}}}`);
      return v.includes('<') ? v : Core.esc(v);
    });
  return { out, used };
}

const icon = (id) => `<svg class="i" aria-hidden="true"><use href="#i-${id}"/></svg>`;
const wordsFor = (L) => ({
  ...L.page, lang: L.lang, locale: L.locale, pictures: L.pictures, url: R.site + L.path, home: L.path,
  otherPath: L.other.path, otherLang: L.other.lang, otherName: L.other.name,
  site: R.site, repo: R.repo, dmg: R.dmg, sha256: R.sha256, start: L.ui.tour.at(-1), firstSpelling: L.spellings[0][1],
});

function listsFor(L, data) {
  const start = L.ui.tour.at(-1), rows = Core.search(start, Core.prepare(structuredClone(data)), false), t = data.t, e = Core.esc;
  return {
    ICONS: read('src/icons.svg').replace(/<\/svg>\s*$/, () => facets.symbol('facets', { flip: true }) + '</svg>'), STAGE: facets(), END: facets({ calm: true }),
    CHIPS: L.chips.map(([q, about]) => `<li><button type="button" data-q="${e(q)}"><kbd>${e(q)}</kbd><span>${e(about)}</span></button></li>`).join(''),
    LIST: Core.listHTML(rows, 0, t), PREVIEW: Core.previewHTML(rows[0], t), DOCK: Core.dockHTML(rows[0], t),
    SHEETS: Sheets.html(L.spellings[0][0]),
    SPELLINGS: L.spellings.map(([q, say], i) => `<button type="button" aria-pressed="${i === 0}" data-p="${e(q)}" data-say="${e(say)}">${e(q)}</button>`).join(''),
    TOOLS: toolsHTML(L.tools, L.layouts, facets.use('facets')),
    VAULT: L.vault.map(([dt, dd]) => `<div><dt>${e(dt)}</dt><dd>${e(dd)}</dd></div>`).join(''),
    NETWORK: L.network.rows.map(([a, b, c]) => `<tr><th scope="row">${e(a)}</th><td data-l="${e(L.network.sent)}">${e(b)}</td><td data-l="${e(L.network.to)}">${e(c)}</td></tr>`).join(''),
    STEPS: L.steps.map(([h, p]) => `<li><h3>${e(h)}</h3><p>${e(p)}</p></li>`).join(''),
    LOG: L.log.map(([v, iso, date, ps]) => `<li><h3>${v}</h3><time datetime="${iso}">${date}</time>${ps.map((p) => `<p>${e(p)}</p>`).join('')}</li>`).join(''),
  };
}

// The heading fonts only hold the characters they were cut for (fonts/*.txt).
const headingText = (html) => [...html.matchAll(/<h[12][^>]*>(.*?)<\/h[12]>|class="logo".*?<span[^>]*>(.*?)<\/span>/gs)]
  .map((m) => (m[1] ?? m[2]).replace(/<[^>]+>/g, '').replace(/&amp;/g, '&')).join('') + '0123456789.';
const charsFor = (html) => [...new Set(headingText(html))].filter((c) => c !== '\n').sort().join('');
const font = (file, family, weight) => `@font-face{font-family:"${family}";src:url(data:font/woff2;base64,${readFileSync(at(`fonts/${file}.woff2`)).toString('base64')}) format("woff2");font-weight:${weight};font-display:swap}`;

const inBrowser = (file) => read(file).replace(/^if \(typeof module.*$/gm, '').trim();
const json = (value) => JSON.stringify(value).replace(/</g, '\\u003c');

const chars = process.argv.includes('--chars'), files = new Map();
const asset = (name, type, content) => {
  const path = `assets/${name}.${sha(content, 'hex').slice(0, 10)}.${type}`;
  files.set(path, content);
  return '/' + path;
};

for (const L of LANGS) {
  const id = L.pictures, folder = L.path.slice(1), used = new Set();
  const withPictures = (text) => text.replace(/\bimg\/([\w-]+)\.webp/g, (_, name) => {
    used.add(name);
    return asset(`${id}-${name}`, 'webp', readFileSync(at(`img/${id}/${name}.webp`)));
  });
  const data = { ...L.launcher, items: L.launcher.items.map((it) => (it.image ? { ...it, image: `img/${it.image}.webp` } : it)) };
  const fonts = font(`song.${id}`, 'Oribar Song', 900);
  const css = asset(id, 'css', read('src/page.css').replace('/*FONTS*/', () => fonts + font('kai', 'Oribar Kai', 500)));
  const script = [inBrowser('src/core.js'), inBrowser('src/sheets.js'), `const DATA = ${json(data)};`, `const UI = ${json(L.ui)};`, read('src/page.js').replaceAll('/*GLYPH*/', read('src/glyph.txt').trim())];
  const js = asset(id, 'js', withPictures(`{\n${script.join('\n')}\n}\n`));

  const words = { ...wordsFor(L), css, js };
  const page = fill(read('src/page.html'), words, listsFor(L, data), id);
  const missing = fill(read('src/404.html'), words, { ICONS: read('src/icons.svg') }, id + ' 404');
  const unused = Object.keys(L.page).filter((k) => !page.used.has(k) && !missing.used.has(k));
  if (unused.length) fail(`${id}.js: never used: ${unused.join(', ')}`);

  const need = charsFor(page.out + missing.out);
  if (chars) { writeFileSync(at(`fonts/song.${id}.txt`), need); continue; }
  const have = new Set(read(`fonts/song.${id}.txt`)), lacking = [...need].filter((c) => !have.has(c));
  if (lacking.length) fail(`headings use characters the ${id} font lacks: ${lacking.join('')}. Run: node build.mjs --chars && python3 fonts.py <font folder>`);

  files.set(folder + 'index.html', withPictures(page.out));
  files.set(folder + '404.html', missing.out.replace('/*FONTS*/', () => fonts));
  const idle = readdirSync(at(`img/${id}`)).map((f) => f.replace('.webp', '')).filter((name) => !used.has(name));
  if (idle.length) fail(`img/${id}: never used: ${idle.join(', ')}`);
}
if (chars) { console.log('build: wrote fonts/song.zh.txt and fonts/song.en.txt, now run fonts.py'); process.exit(); }

// Cloudflare adds its statistics script to pages unless they say no-transform. It doesn't compress them
// then either, which is why styles and scripts have their own files.
// https://developers.cloudflare.com/web-analytics/faq/
files.set('_headers', `/*
  Cache-Control: public, max-age=0, must-revalidate, no-transform
  Content-Security-Policy: default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self'; font-src data:; base-uri 'none'; form-action 'none'; frame-ancestors 'none'
  X-Content-Type-Options: nosniff
  Referrer-Policy: strict-origin-when-cross-origin
/assets/*
  ! Cache-Control
  Cache-Control: public, max-age=31536000, immutable
`);
files.set('robots.txt', `User-agent: *\nAllow: /\nSitemap: ${R.site}/sitemap.xml\n`);
files.set('sitemap.xml', `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${LANGS.map((L) => `<url><loc>${R.site}${L.path}</loc></url>`).join('')}</urlset>\n`);
for (const name of readdirSync(at('public'))) files.set(name, readFileSync(at(`public/${name}`)));
for (const name of readdirSync(at('fonts')).filter((n) => n.startsWith('OFL-'))) files.set(`licenses/${name}`, readFileSync(at(`fonts/${name}`)));

rmSync(at('dist'), { recursive: true, force: true });
for (const [name, content] of files) {
  const to = at(`dist/${name}`);
  mkdirSync(new URL('.', to), { recursive: true });
  writeFileSync(to, content);
}
const kilobytes = (name) => Math.round(Buffer.byteLength(files.get(name)) / 1024);
console.log(`build: ${files.size} files; / ${kilobytes('index.html')} KB, /en/ ${kilobytes('en/index.html')} KB`);
