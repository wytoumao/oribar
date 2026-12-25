// The tool list: one row per tool plus the picture it opens. The words come from zh.js and en.js as
// [name, how to open it when there is no shortcut, text, picture description, second description].
// Window frames are fractions of the screen, copied from Sources/OribarCore/WindowLayoutPreset.swift.
const T3 = 1 / 3, W = 0.625, H = 0.6;
const FRAMES = [
  [0, 0, .5, 1], [.5, 0, .5, 1], [0, 0, 1, .5], [0, .5, 1, .5],
  [0, 0, .5, .5], [.5, 0, .5, .5], [0, .5, .5, .5], [.5, .5, .5, .5],
  [0, 0, T3, 1], [T3, 0, T3, 1], [2 * T3, 0, T3, 1], [0, 0, 2 * T3, 1], [T3, 0, 2 * T3, 1],
  [0, 0, .75, 1], [.25, 0, .75, 1], [0, 0, 1, .75], [0, .25, 1, .75],
  [0, 0, .8, 1], [.2, 0, .8, 1], [0, 0, 1, .8], [0, .2, 1, .8],
  [0, 0, 1, 1], [.05, .05, .9, .9],
  [(1 - W) / 2, (1 - H) / 2, W, H], [(1 - W) / 2, 0, W, H], [0, (1 - H) / 2, W, H], [(1 - W) / 2, 1 - H, W, H], [1 - W, (1 - H) / 2, W, H],
  [.12, .12, .76, .76], [.26, .27, .48, .46],
];
const box = ([x, y, w, h]) => `left:${(x * 100).toFixed(2)}%;top:${(y * 100).toFixed(2)}%;width:${(w * 100).toFixed(2)}%;height:${(h * 100).toFixed(2)}%`;
const img = (src, w, h, alt, attr = '') => `<img src="img/${src}.webp" width="${w}" height="${h}" loading="lazy"${attr} alt="${alt}">`;
const shown = (px) => ` style="width:min(90%,${px}px)"`;

const TOOLS = [
  { id: 'clipboard', keys: '⇧⌘C', figure: (w) => `<div class="pair">${img('clipboard', 400, 590, w[3])}${img('sequential', 340, 480, w[4])}</div>` },
  { id: 'shot', keys: '⇧⌘A', cls: ' flush', figure: (w) => img('annotate', 747, 600, w[3], ' class="full"') },
  { id: 'cutout', figure: (w) => img('cutout', 680, 480, w[3], shown(640)) },
  { id: 'ocr', keys: '⌥A', figure: (w) => img('ocr', 520, 360, w[3], shown(640)) },
  { id: 'shot-translate', keys: '⌥S', figure: (w) => img('shot-translate', 560, 340, w[3], shown(660)) },
  { id: 'translate', keys: '⌥D', figure: (w) => img('translate', 560, 430, w[3], shown(640)) },
  { id: 'snippets', keys: '⌥N', figure: (w) => img('snippets', 780, 520, w[3], shown(680)) },
  { id: 'notes', keys: '⌥F', figure: (w) => img('notes', 480, 360, w[3], shown(620)) },
  { id: 'chat', keys: '⌥I', figure: (w) => img('chat', 680, 520, w[3], shown(660)) },
  { id: 'layouts', figure: (w, names) => `<div class="snap"><span class="screen" id="snap-screen"><i style="${box(FRAMES[0])}"></i></span><p id="snap-name" aria-live="polite">${names[0]}</p><div class="presets" id="presets" role="group" aria-label="${w[3]}">${FRAMES.map((f, i) => `<button type="button" aria-pressed="${i === 0}" aria-label="${names[i]}" data-box="${box(f)}"><i style="${box(f)}"></i></button>`).join('')}</div></div>` },
];

const toolsHTML = (words, names, facets) => TOOLS.map((t, i) => {
  const w = words[t.id];
  return `
<li><button type="button" class="tab" id="tab-${t.id}" aria-expanded="${i === 0}" aria-controls="pane-${t.id}"><b>${w[0]}</b>${t.keys ? `<kbd>${t.keys}</kbd>` : `<small>${w[1]}</small>`}<span>${w[2]}</span></button>
<div class="pane${t.cls || ''}" id="pane-${t.id}" role="region" aria-labelledby="tab-${t.id}"${i === 0 ? '' : ' hidden'}>${facets}${t.figure(w, names)}</div></li>`;
}).join('');

module.exports = { TOOLS, FRAMES, toolsHTML };
