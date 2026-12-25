// Drives headless Chrome over its debugging protocol, and serves dist/ with its _headers, so the
// browser checks and the picture script need no packages.
import { spawn } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { extname, join } from 'node:path';

const CHROME = process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
export const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

const TYPES = { '.html': 'text/html; charset=utf-8', '.css': 'text/css; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.webp': 'image/webp', '.png': 'image/png', '.svg': 'image/svg+xml', '.ico': 'image/x-icon', '.txt': 'text/plain; charset=utf-8', '.xml': 'application/xml' };

/**
 * Serves a folder the way the real host does: _headers rules, folder indexes and the nearest 404 page.
 * `delays` holds back some files, { '.css': 600 } for example, like a slow connection might.
 */
export async function serve(dir, delays = {}) {
  const rules = [];
  for (const line of readFileSync(join(dir, '_headers'), 'utf8').split('\n')) {
    if (/^\S/.test(line)) rules.push({ path: line.trim(), headers: [] });
    else if (line.trim()) rules.at(-1).headers.push(line.trim().split(/:\s(.*)/s).slice(0, 2)); // "! Name" drops an earlier header
  }
  const server = createServer(async (request, response) => {
    const path = new URL(request.url, 'http://localhost').pathname;
    let file = join(dir, path.endsWith('/') ? path + 'index.html' : path), status = 200;
    if (path.includes('..') || !existsSync(file) || !statSync(file).isFile()) {
      status = 404;
      file = join(dir, path.startsWith('/en/') ? 'en/404.html' : '404.html');
    }
    for (const rule of rules) if (rule.path === path || (rule.path.endsWith('*') && path.startsWith(rule.path.slice(0, -1)))) for (const [name, value] of rule.headers) { if (value) response.appendHeader(name, value); else response.removeHeader(name.slice(2)); }
    await sleep(delays[extname(file)] ?? 0);
    response.writeHead(status, { 'Content-Type': TYPES[extname(file)] || 'application/octet-stream' });
    response.end(readFileSync(file));
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  return { url: `http://127.0.0.1:${server.address().port}`, close: () => server.close() };
}

export async function launch() {
  const profile = mkdtempSync(join(tmpdir(), 'oribar-site-')), portFile = join(profile, 'DevToolsActivePort');
  const chrome = spawn(CHROME, ['--headless=new', '--hide-scrollbars', '--no-first-run', '--no-default-browser-check', '--disable-extensions', '--remote-debugging-port=0', `--user-data-dir=${profile}`, 'about:blank'], { stdio: 'ignore' });
  for (let i = 0; i < 100 && !existsSync(portFile); i++) await sleep(100);
  await sleep(150);
  const port = readFileSync(portFile, 'utf8').split('\n')[0];

  /** Opens a tab. Everything the page logs as an error or asks the network for is recorded. */
  async function page(url, { width = 1440, height = 900, scale = 1, phone = false, reduced = false, scripts = true, wait = true } = {}) {
    const tab = await (await fetch(`http://127.0.0.1:${port}/json/new?about:blank`, { method: 'PUT' })).json(), socket = new WebSocket(tab.webSocketDebuggerUrl);
    await new Promise((done) => { socket.onopen = done; });
    const waiting = new Map(), errors = [], requests = [];
    let id = 0, loaded;
    const load = new Promise((done) => { loaded = done; });
    socket.onmessage = ({ data }) => {
      const m = JSON.parse(data);
      if (m.id) { waiting.get(m.id)(m.result ?? m); waiting.delete(m.id); }
      else if (m.method === 'Page.loadEventFired') loaded();
      else if (m.method === 'Network.requestWillBeSent') requests.push(m.params.request.url);
      else if (m.method === 'Runtime.exceptionThrown') errors.push(m.params.exceptionDetails.exception?.description ?? m.params.exceptionDetails.text);
      else if (m.method === 'Log.entryAdded' && m.params.entry.level === 'error') errors.push(m.params.entry.text);
    };
    const send = (method, params = {}) => new Promise((done) => { waiting.set(++id, done); socket.send(JSON.stringify({ id, method, params })); });
    for (const domain of ['Page', 'Runtime', 'Log', 'Network']) await send(`${domain}.enable`);
    await send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: scale, mobile: phone });
    if (phone) await send('Emulation.setTouchEmulationEnabled', { enabled: true });
    if (reduced) await send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-reduced-motion', value: 'reduce' }] });
    if (!scripts) await send('Emulation.setScriptExecutionDisabled', { value: true });
    await send('Page.navigate', { url });
    if (wait) await load;

    const run = async (code) => {
      const r = await send('Runtime.evaluate', { expression: code, returnByValue: true, awaitPromise: true, userGesture: true });
      if (r.exceptionDetails) throw new Error(`${code}\n${r.exceptionDetails.exception?.description}`);
      return r.result.value;
    };
    const key = async (name, code, number, modifiers = 0) => {
      for (const type of ['keyDown', 'keyUp']) await send('Input.dispatchKeyEvent', { type, key: name, code, windowsVirtualKeyCode: number, modifiers });
      await sleep(40);
    };
    const type = async (text) => { await send('Input.insertText', { text }); await sleep(60); };
    const click = async (selector, times = 1) => {
      const q = `document.querySelector(${JSON.stringify(selector)})`;
      await run(`${q}.scrollIntoView({ block: 'center', behavior: 'instant' })`);
      await sleep(120);
      const [x, y] = await run(`(() => { const r = ${q}.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()`);
      if (phone) {
        await send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
        await send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
      } else for (let n = 1; n <= times; n++) for (const kind of ['mousePressed', 'mouseReleased']) await send('Input.dispatchMouseEvent', { type: kind, x, y, button: 'left', clickCount: n });
      await sleep(160);
    };
    const picture = async ({ full = false, transparent = false } = {}) => {
      if (transparent) await send('Emulation.setDefaultBackgroundColorOverride', { color: { r: 0, g: 0, b: 0, a: 0 } });
      const tall = full && (await send('Page.getLayoutMetrics')).cssContentSize.height;
      const shot = await send('Page.captureScreenshot', { format: 'png', ...(full && { captureBeyondViewport: true, clip: { x: 0, y: 0, width, height: Math.ceil(tall), scale: 1 } }) });
      return Buffer.from(shot.data, 'base64');
    };
    const resize = (w, h = height) => send('Emulation.setDeviceMetricsOverride', { width: w, height: h, deviceScaleFactor: scale, mobile: phone });
    return { run, key, type, click, picture, resize, errors, requests, close: () => socket.close() };
  }

  const close = async () => { chrome.kill('SIGKILL'); await sleep(200); rmSync(profile, { recursive: true, force: true }); };
  return { page, close };
}
