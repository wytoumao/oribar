// Row builders for the launcher samples. `w` holds the words that differ between the two languages.
module.exports = (w) => ({
  app: (title, py, glyph, tone, file, about, [version, created, opened], extra) => ({
    id: file, kind: 'app', group: 'app', title, py, glyph, tone, sub: `/Applications/${file}.app`, about,
    meta: [[w.path, `/Applications/${file}.app`], [w.version, version], [w.created, created], [w.opened, opened]], ...extra,
  }),
  file: (title, py, glyph, tone, dir, about, date, extra) => ({
    id: title, kind: 'file', group: 'doc', title, py, glyph, tone, sub: dir, about, meta: [[w.path, `${dir}/${title}`], [w.modified, date]], ...extra,
  }),
  // `alt` is the name in the reader's language; the app lists its commands under English names.
  command: (title, alt, altPy, keyword, icon, confirm) => ({
    id: keyword, kind: 'command', group: 'app', title, alt, altPy, icon, tone: 'ink', keys: [keyword],
    sub: `${alt ? alt + ' · ' : ''}Keyword: ${keyword}${confirm ? ' (Confirm)' : ''}`, about: alt || w.command, meta: [[w.keyword, keyword], [w.confirm, confirm ? w.yes : w.no]],
  }),
  layout: (title, preset, frame, keys) => ({
    id: preset, kind: 'window', group: 'app', title, icon: 'window', tone: 'teal', frame, keys, sub: `Window Management · ${preset}`,
  }),
  site: (id, title, py, keys, sub, about, url) => ({ id, kind: 'site', group: 'app', title, py, keys, icon: 'bird', sub, about, url, boost: 40 }),
});
