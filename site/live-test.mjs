// Compares what a browser gets from the live site with dist/, byte for byte, and checks the headers and
// redirects. It asks as a browser because Cloudflare changes pages for browsers only.
//   node live-test.mjs                          https://oribar.bolab.dev
//   SITE=http://127.0.0.1:8787 node live-test.mjs   a local `wrangler dev`
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { createRequire } from 'node:module';

const R = createRequire(import.meta.url)('./src/release.js'), SITE = process.env.SITE || R.site;
const dist = new URL('dist/', import.meta.url), read = (f) => readFileSync(new URL(f, dist));
const POLICY = read('_headers').toString().match(/Content-Security-Policy: (.*)/)[1];
const TYPES = { html: 'text/html', css: 'text/css', js: 'javascript', webp: 'image/webp', png: 'image/png', svg: 'image/svg+xml', ico: 'image/', txt: 'text/plain', xml: 'application/xml' };

async function check() {
  const wrong = [];
  const headers = { Accept: 'text/html,*/*', 'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36' };
  const get = (path) => fetch(SITE + path, { redirect: 'manual', cache: 'no-store', headers });
  const same = async (path, file, status = 200) => {
    const answer = await get(path), body = Buffer.from(await answer.arrayBuffer()), header = (name) => answer.headers.get(name) || '';
    if (answer.status !== status) wrong.push(`${path}: status ${answer.status}, not ${status}`);
    if (!body.equals(read(file))) wrong.push(`${path}: not the same as dist/${file} (${body.length} bytes)`);
    if (!header('content-type').includes(TYPES[file.split('.').pop()])) wrong.push(`${path}: type ${header('content-type')}`);
    if (header('content-security-policy') !== POLICY) wrong.push(`${path}: another security policy: ${header('content-security-policy').slice(0, 80)}`);
    if (header('x-content-type-options') !== 'nosniff') wrong.push(`${path}: no nosniff`);
    const caching = path.startsWith('/assets/') ? 'public, max-age=31536000, immutable' : 'public, max-age=0, must-revalidate, no-transform';
    if (header('cache-control') !== caching) wrong.push(`${path}: caching ${header('cache-control')}`);
    if (SITE.startsWith('https:') && /\.(css|js)$/.test(path) && !header('content-encoding')) wrong.push(`${path}: not compressed`);
  };
  const files = readdirSync(dist, { recursive: true }).filter((f) => f !== '_headers' && !f.endsWith('404.html') && statSync(new URL(f, dist)).isFile());
  await Promise.all([
    ...files.map((f) => same('/' + f.replace(/index\.html$/, ''), f)),
    same('/no-such-page', '404.html', 404),
    same('/en/no-such-page', 'en/404.html', 404),
    get('/en').then((a) => { if (![301, 307, 308].includes(a.status) || new URL(a.headers.get('location'), SITE).pathname !== '/en/') wrong.push(`/en: ${a.status} to ${a.headers.get('location')}`); }),
  ]);
  return { wrong, count: files.length };
}

// A new version takes a moment to reach every Cloudflare location.
for (let tries = 1; ; tries++) {
  const { wrong, count } = await check().catch((e) => ({ wrong: [String(e.cause || e)] }));
  if (!wrong.length) { console.log(`live-test: ${count} files at ${SITE} are the ones in dist/`); break; }
  if (tries === 9) { console.log(`live-test: FAILED\n  ${wrong.join('\n  ')}`); process.exit(1); }
  await new Promise((done) => setTimeout(done, 5000));
}
