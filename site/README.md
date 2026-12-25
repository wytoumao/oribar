# oribar.bolab.dev

The website of Oribar: Chinese at `/`, English at `/en/`. It is plain HTML that a small Node script
builds, hosted on Cloudflare Workers static assets (free plan, no server code). There are no packages
to install. You need Node 22, and for the browser tests a Mac with Google Chrome and Xcode's `swift`.

| Command | What it does |
|---|---|
| `node build.mjs` | Builds `dist/` |
| `node --test test.mjs` | Checks the launcher logic and the built pages |
| `node browser-test.mjs` | Uses the built site like a visitor would, in Chrome and in Safari's engine |
| `CLOUDFLARE_API_TOKEN=… ./deploy.sh` | Does all of that, publishes, then checks the live site |

The token needs write access to Workers Scripts and Workers Routes. Never put it in this repository.

## After a release

1. In `src/release.js`, change the version, the size and the SHA-256 of the new DMG.
2. In `src/zh.js` and `src/en.js`, add the version to the top of `log` and drop the oldest one.
3. Run `./deploy.sh`. The DMG must already be on the GitHub release page, because the button links to it.

The first release after 1.0.6 looks up IP addresses at `ipwho.is`. When it is out, change `ip-api.com` in
`network.rows` of `src/zh.js` and `src/en.js`, then delete this paragraph.

## Where things are

- `src/zh.js` and `src/en.js` hold every word. Both have the same keys, and the build stops if a word
  is missing or unused.
- `src/page.html`, `src/page.css` and `src/page.js` are shared by both languages. `src/core.js` is the
  launcher on the page: it matches pinyin, sums and amounts the way `PinyinEngine.swift` and
  `CalculatorEngine.swift` do.
- `fonts/` has the heading fonts, cut down to the characters in use. The build tells you when a heading
  needs a new character. Then run `node build.mjs --chars` and `python3 fonts.py <font folder>`.
- `public/` has the link preview pictures and icons. Run `node pictures.mjs` after changing the headline.
- `img/` has the app's own windows, drawn by `--self-test-capture` with sample content.

## Rules

- Only say what the app really does. Check each claim against the code before it goes on the page.
- Never use pictures from `qa-reports/`. They show a real desktop.
- The pages load nothing from other sites and send nothing anywhere. The `Content-Security-Policy` in
  `_headers` enforces this, and the browser tests check it. `build.mjs` explains the `no-transform`
  header, which keeps Cloudflare from adding its statistics script.
