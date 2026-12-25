// Draws the link preview pictures and the site icons into public/. Run it after changing the
// headline or the bird: node pictures.mjs
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { launch } from './chrome.mjs';

const require = createRequire(import.meta.url), at = (p) => new URL(p, import.meta.url);
const facets = require('./src/facets.js'), R = require('./src/release.js');
const font = (l) => `@font-face{font-family:Song;font-weight:900;src:url(data:font/woff2;base64,${readFileSync(at(`fonts/song.${l}.woff2`)).toString('base64')})}`;
const birdPaths = '<path d="M58 43 24 31l23 16Z" opacity=".62"/><path d="M19 63l25-1 3-15Z" opacity=".78"/><path d="M44 62l20-7-6-12-11 4Z" opacity=".94"/><path d="M38 17l20 26-11 4Z"/><path d="M58 43l13-8 13 5Z"/><path d="M58 43l26-3-20 15Z" opacity=".8"/>';
const icon = (round, size) => `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop stop-color="#34c79a"/><stop offset=".36" stop-color="#0a9fcd"/><stop offset="1" stop-color="#1d4f9f"/></linearGradient></defs><rect width="100" height="100" rx="${round}" fill="url(#g)"/><g fill="#fff" transform="translate(50 51) scale(${size}) translate(-51.5 -40)">${birdPaths}</g></svg>`;

const share = (L) => `<!DOCTYPE html><html lang="${L.lang}"><meta charset="utf-8"><style>${font(L.pictures)}
*{box-sizing:border-box;margin:0}body{position:relative;width:1200px;height:630px;overflow:hidden;background:#fff;color:#0b1b2b;font-family:-apple-system,"PingFang SC",sans-serif}
.name{position:absolute;left:72px;top:58px;display:flex;align-items:center;gap:14px;font-size:34px;font-weight:700}.name svg{width:60px;height:55px}.name span{font:900 28px Song;color:#41566a}
h1{position:absolute;left:72px;top:172px;font:900 ${L.lang === 'en' ? 66 : 76}px/${L.lang === 'en' ? 1.14 : 1.28} Song;letter-spacing:${L.lang === 'en' ? '-.012em' : 0}}h1 span{display:block}
.sheet{position:absolute;left:726px;top:8px;width:470px;height:470px;overflow:visible}.ghost{fill:none;stroke:#bcdcee;stroke-width:.36;stroke-dasharray:1.5 1.1}
.band{position:absolute;inset:auto 0 0;height:172px;overflow:hidden;clip-path:polygon(0 52px,100% 0,100% 100%,0 100%);background:#0369a1}.band .facets{position:absolute;left:0;top:-120px;width:100%;height:560px}.facets path{stroke-width:1;vector-effect:non-scaling-stroke}.facets path+path{stroke:none}.facets .crease{fill:none;stroke:#fff;stroke-opacity:.3}
.band p{position:absolute;left:72px;bottom:34px;color:#fff;font-size:28px;font-weight:600}</style>
${readFileSync(at('src/icons.svg'), 'utf8')}
<svg class="sheet" viewBox="4 4 92 92"><path class="ghost" d="M14 14H86V86H14ZM14 50H86M50 14V86M14 14 86 86M86 14 14 86M86 14H158M86 86H158M86 50H158M122 14V86M86 14l72 72M158 14 86 86"/><path d="M16 76Q34 74 56 57" fill="none" stroke="url(#g-trail)" stroke-width="1.4" stroke-linecap="round"/><path d="M58 43 24 31l23 16Z" fill="url(#g-far)"/><path d="M19 63l25-1 3-15Z" fill="url(#g-belly)"/><path d="M44 62l20-7-6-12-11 4Z" fill="url(#g-mid)"/><path d="M38 17l20 26-11 4Z" fill="url(#g-hero)"/><path d="M58 43l13-8 13 5Z" fill="#0EA5E9"/><path d="M58 43l26-3-20 15Z" fill="#0369A1"/></svg>
<p class="name"><svg><use href="#i-mark"/></svg>Oribar<span>折羽</span></p><h1>${L.page.heroHead}</h1><div class="band">${facets({ calm: true })}<p>${new URL(R.site).host}${L.path === '/' ? '' : L.path}</p></div></html>`;

/** Packs PNGs into one .ico file. */
function ico(pngs) {
  const head = Buffer.alloc(6 + 16 * pngs.length);
  head.writeUInt16LE(1, 2);
  head.writeUInt16LE(pngs.length, 4);
  let offset = head.length;
  pngs.forEach(({ size, png }, i) => {
    const at = 6 + 16 * i;
    head.writeUInt8(size, at); head.writeUInt8(size, at + 1);
    head.writeUInt16LE(1, at + 4); head.writeUInt16LE(32, at + 6);
    head.writeUInt32LE(png.length, at + 8); head.writeUInt32LE(offset, at + 12);
    offset += png.length;
  });
  return Buffer.concat([head, ...pngs.map((p) => p.png)]);
}

const chrome = await launch();
const draw = async (html, width, height) => {
  const p = await chrome.page('data:text/html;base64,' + Buffer.from(html).toString('base64'), { width, height });
  await p.run('document.fonts.ready.then(() => 1)');
  const png = await p.picture({ transparent: true });
  p.close();
  return png;
};
const square = (svg, size) => draw(`<style>*{margin:0}svg{display:block;width:${size}px;height:${size}px}</style>${svg}`, size, size);

mkdirSync(at('public'), { recursive: true });
for (const L of [require('./src/zh.js'), require('./src/en.js')]) writeFileSync(at(`public/share-${L.pictures}.png`), await draw(share(L), 1200, 630));
writeFileSync(at('public/icon.svg'), icon(23, 1.18) + '\n');
writeFileSync(at('public/apple-touch-icon.png'), await square(icon(0, 1.02), 180));
writeFileSync(at('public/favicon.ico'), ico([{ size: 16, png: await square(icon(22, 1.28), 16) }, { size: 32, png: await square(icon(23, 1.22), 32) }]));
await chrome.close();
console.log('pictures: share-zh.png, share-en.png, icon.svg, apple-touch-icon.png, favicon.ico');
