// The big sheets of coloured paper behind the launcher, the tool pictures and the footer: flat
// facets that meet on sharp creases, in the bird's own colours. `calm` keeps every facet dark
// enough for white text (footer); the stage gets the same treatment on narrow screens in page.css.
const V = { a: [0, 0], b: [330, 0], c: [700, 0], d: [1000, 0], e: [1000, 190], f: [1000, 730], g: [1000, 1000], h: [845, 1000], i: [455, 1000], j: [0, 1000], k: [205, 610], m: [575, 340] };
const FACETS = [
  ['abk', '#0a6399', 1], ['akj', '#075985', -1], ['jki', '#0c4a6e', 1], ['bmk', '#0369a1', -1], ['bcm', '#0284c7', 1, '#0b6ba6'],
  ['cdem', '#0ea5e9', -1, '#0576b4'], ['efm', '#0284c7', 1, '#075f94'], ['fhm', '#0891b2', -1, '#07527c'], ['fgh', '#10b981', 1, '#0a456b'], ['khm', '#0b5c94', 1, '#0a4f80'], ['kih', '#0369a1', -1, '#0c4a6e'],
];
const CREASES = ['bk', 'kj', 'ki', 'bm', 'km', 'cm', 'em', 'fm', 'hm', 'hf', 'kh'];
const drawing = ({ flip = false, calm = false } = {}) => {
  const p = (k) => { const [x, y] = V[k]; return `${flip ? 1000 - x : x} ${y}`; };
  return `${FACETS.map(([k, c, l, dark]) => { const d = 'M' + [...k].map(p).join('L') + 'Z', fill = calm && dark ? dark : c; return `<path class="f-${k}" d="${d}" fill="${fill}" stroke="${fill}"/><path d="${d}" fill="url(#${l > 0 ? 'lit' : 'dim'})"/>`; }).join('')}<path class="crease" d="${CREASES.map(([a, b]) => `M${p(a)}L${p(b)}`).join('')}"/>`;
};
const size = 'viewBox="0 0 1000 1000" preserveAspectRatio="none"';
const facets = (look) => `<svg class="facets" ${size} aria-hidden="true">${drawing(look)}</svg>`;
/** The same drawing, defined once and shown in several places with facets.use(id). */
facets.symbol = (id, look) => `<symbol id="${id}" ${size}><g class="facets">${drawing(look)}</g></symbol>`;
facets.use = (id) => `<svg class="facets" aria-hidden="true"><use href="#${id}"/></svg>`;
module.exports = facets;
