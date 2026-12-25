// The five practice sheets for 网易云音乐: which ones a query matches, and which letters it used.
if (typeof module !== 'undefined') var Core = require('./core.js'); // on the page, core.js comes first
const Sheets = (() => {
  const WORD = '网易云音乐';
  const TONES = [{ wang: 'wǎng' }, { yi: 'yì' }, { yun: 'yún' }, { yin: 'yīn' }, { yue: 'yuè', le: 'lè' }];
  const tokens = Core.tokenize(WORD, 'wang yi yun yin yue/le');
  function state(q) {
    const m = Core.match(q, WORD, tokens) || { hit: [], used: {} };
    return [...WORD].map((_, i) => {
      const u = (m.used || {})[i];
      const toned = (u && TONES[i][u.py]) || Object.values(TONES[i])[0];
      const n = u ? u.n : 0;
      return { on: m.hit.includes(i), label: n ? `<i>${toned.slice(0, n)}</i>${toned.slice(n)}` : toned };
    });
  }
  const lines = '<path d="M0 50H100M50 0V100M0 0 100 100M100 0 0 100"/>';
  const html = (q) => state(q).map((s, i) => `<div class="cell${s.on ? ' on' : ''}" style="--n:${i}"><span lang="zh-Latn-pinyin">${s.label}</span><div class="sheet"><div class="turn"><div class="side back"><svg viewBox="0 0 100 100" aria-hidden="true">${lines}</svg><b>${WORD[i]}</b></div><div class="side front" aria-hidden="true"><svg viewBox="0 0 100 100"><path class="lit" d="M0 0H100L0 100Z" fill="#fff" fill-opacity=".13"/>${lines}</svg><b>${WORD[i]}</b></div></div></div></div>`).join('');
  return { state, html };
})();
if (typeof module !== 'undefined') module.exports = Sheets;
