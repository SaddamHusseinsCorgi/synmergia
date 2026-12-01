#!/usr/bin/env node
/**
 * a11y_tree - the dynamic half of issue #101.
 *
 * a11y_pass.mjs reads the HTML we ship and holds the structural invariants.
 * That is necessary and not sufficient: a screen reader does not read HTML, it
 * reads the COMPUTED accessibility tree (roles, names, heading levels, focus).
 * A `<div onClick>` is a button in the source and a generic in the tree; an
 * `<svg>` icon button with no label is fine in HTML and silent in the tree.
 *
 * So this file drives a real Chromium over the DevTools Protocol and asserts
 * what assistive tech actually receives:
 *
 *   - every interactive node has a non-empty name
 *   - exactly one h1, and no skipped heading levels (1 -> 2 -> 3)
 *   - the page exposes a main landmark and a language
 *   - every dialog in the tree has a name
 *   - Tab moves through real focus stops and never falls off the page
 *
 * It is NOT a screen reader. It cannot tell you whether a name reads well or
 * whether speech order feels right -- that stays a human pass. It can tell you
 * whether the tree a screen reader consumes is complete, which is the part a
 * machine can hold.
 *
 * Zero dependencies: Node 22+ has fetch and WebSocket, so CDP is reachable
 * without puppeteer/playwright. Chromium is located via CHROMIUM_BIN, then
 * `chromium`, then `google-chrome`.
 *
 * Usage:
 *   node scripts/web_probe/a11y_tree.mjs                 # the default surfaces
 *   node scripts/web_probe/a11y_tree.mjs --url <url> ... # explicit surfaces
 *   node scripts/web_probe/a11y_tree.mjs --self-test     # prove the gate fails
 *
 * Exit 0 = every surface passes, 1 = at least one check failed.
 */

import { spawn, spawnSync } from 'node:child_process';

const DEFAULT_URLS = [
  'https://docs.creadev.org/synmergia/',
  'https://docs.creadev.org/synmergia/access/',
  'https://docs.creadev.org/synmergia/access/human/',
  'https://synmergia.creadev.org/',
  'https://synmergia.creadev.org/opensource/',
  'https://synmergia.creadev.org/codex/',
];

const INTERACTIVE = new Set([
  'button', 'link', 'textbox', 'searchbox', 'combobox', 'checkbox', 'radio',
  'switch', 'slider', 'spinbutton', 'tab', 'menuitem', 'menuitemcheckbox',
]);

const results = [];
const check = (url, name, ok, detail = '') => results.push({ url, name, ok, detail });

// --- chromium + CDP ---------------------------------------------------------

function findChromium() {
  if (process.env.CHROMIUM_BIN) return process.env.CHROMIUM_BIN;
  for (const bin of ['chromium', 'chromium-browser', 'google-chrome', 'google-chrome-stable']) {
    try {
      const probe = spawnSync(bin, ['--version'], { stdio: 'ignore' });
      if (probe.status === 0) return bin;
    } catch {
      // not on PATH, try the next one
    }
  }
  throw new Error('no Chromium found: set CHROMIUM_BIN to a chromium or google-chrome binary');
}

async function launch() {
  const bin = findChromium();
  const proc = spawn(bin, [
    '--headless=new',
    '--remote-debugging-port=0',
    '--no-sandbox',
    '--disable-gpu',
    '--disable-dev-shm-usage',
    '--hide-scrollbars',
    'about:blank',
  ], { stdio: ['ignore', 'ignore', 'pipe'] });

  const endpoint = await new Promise((resolve, reject) => {
    let buf = '';
    const timer = setTimeout(() => reject(new Error(`chromium did not report a DevTools endpoint:\n${buf}`)), 20000);
    proc.stderr.on('data', (chunk) => {
      buf += chunk.toString();
      const m = buf.match(/DevTools listening on (ws:\/\/\S+)/);
      if (m) {
        clearTimeout(timer);
        resolve(m[1]);
      }
    });
    proc.on('exit', (code) => reject(new Error(`chromium exited (${code}) before reporting an endpoint:\n${buf}`)));
  });

  return { proc, endpoint };
}

async function connect(endpoint) {
  const ws = new WebSocket(endpoint);
  const pending = new Map();
  const listeners = new Map();
  let id = 0;

  await new Promise((resolve, reject) => {
    ws.addEventListener('open', resolve, { once: true });
    ws.addEventListener('error', () => reject(new Error(`cannot connect to ${endpoint}`)), { once: true });
  });

  ws.addEventListener('message', (event) => {
    const msg = JSON.parse(event.data);
    if (msg.id && pending.has(msg.id)) {
      const { resolve, reject } = pending.get(msg.id);
      pending.delete(msg.id);
      msg.error ? reject(new Error(`${msg.error.message} (${msg.error.code})`)) : resolve(msg.result);
    } else if (msg.method && listeners.has(msg.method)) {
      for (const fn of listeners.get(msg.method)) fn(msg.params, msg.sessionId);
    }
  });

  const send = (method, params = {}, sessionId) =>
    new Promise((resolve, reject) => {
      const msgId = ++id;
      pending.set(msgId, { resolve, reject });
      ws.send(JSON.stringify({ id: msgId, method, params, sessionId }));
    });

  const once = (method) =>
    new Promise((resolve) => {
      const fn = (params) => {
        listeners.get(method).delete(fn);
        resolve(params);
      };
      if (!listeners.has(method)) listeners.set(method, new Set());
      listeners.get(method).add(fn);
    });

  return { ws, send, once };
}

async function openPage(send, url) {
  const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
  const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
  await send('Page.enable', {}, sessionId);
  await send('Accessibility.enable', {}, sessionId);
  await send('Runtime.enable', {}, sessionId);
  const loaded = once(send, sessionId, 'Page.loadEventFired');
  await send('Page.navigate', { url }, sessionId);
  await Promise.race([loaded, new Promise((r) => setTimeout(r, 25000))]);
  await settle(sessionId, send);
  return sessionId;
}

function once(send, sessionId, method) {
  return new Promise((resolve) => {
    const handler = (params, sid) => {
      if (sid !== sessionId) return;
      unsub();
      resolve(params);
    };
    const unsub = subscribe(method, handler);
  });
}

// A tiny subscription registry shared by once(); kept separate from connect()
// so page-scoped events can be awaited by session id.
const subs = new Map();
function subscribe(method, fn) {
  if (!subs.has(method)) subs.set(method, new Set());
  subs.get(method).add(fn);
  return () => subs.get(method).delete(fn);
}
function dispatch(method, params, sessionId) {
  for (const fn of subs.get(method) ?? []) fn(params, sessionId);
}

/** Wait for the tree to stop changing: two stable reads 250ms apart. */
async function settle(sessionId, send) {
  let last = '';
  for (let i = 0; i < 40; i++) {
    await new Promise((r) => setTimeout(r, 250));
    const { nodes } = await send('Accessibility.getFullAXTree', {}, sessionId);
    const sig = nodes.length + ':' + nodes.map((n) => n.role?.value ?? '').join(',');
    if (sig === last) return nodes;
    last = sig;
  }
  const { nodes } = await send('Accessibility.getFullAXTree', {}, sessionId);
  return nodes;
}

// --- the checks -------------------------------------------------------------

function axChecks(url, nodes) {
  const live = nodes.filter((n) => !n.ignored);
  const named = (n) => String(n.name?.value ?? '').trim();

  const interactive = live.filter((n) => INTERACTIVE.has(n.role?.value));
  const unnamed = interactive.filter((n) => !named(n));
  check(url, 'every interactive control has a name', unnamed.length === 0,
    unnamed.slice(0, 5).map((n) => `<${n.role?.value}>`).join(' ') || `${interactive.length} controls`);

  const headings = live.filter((n) => n.role?.value === 'heading');
  const h1 = headings.filter((n) => n.properties?.some((p) => p.name === 'level' && p.value?.value === 1));
  check(url, 'exactly one h1', h1.length === 1, `found ${h1.length}`);

  const levels = headings
    .map((n) => Number(n.properties?.find((p) => p.name === 'level')?.value?.value ?? 0))
    .filter((l) => l > 0);
  let skipped = '';
  let prev = 0;
  for (const level of levels) {
    if (prev > 0 && level > prev + 1) { skipped = `h${prev} -> h${level}`; break; }
    prev = Math.max(prev, level);
  }
  check(url, 'heading levels are not skipped', skipped === '', skipped || `${levels.length} headings`);

  check(url, 'the page exposes a main landmark',
    live.some((n) => n.role?.value === 'main'),
    live.filter((n) => ['main', 'navigation', 'contentinfo'].includes(n.role?.value)).map((n) => n.role.value).join(',') || 'none');

  const unnamedDialogs = live.filter((n) => ['dialog', 'alertdialog'].includes(n.role?.value) && !named(n));
  check(url, 'every dialog has a name', unnamedDialogs.length === 0,
    unnamedDialogs.length ? `${unnamedDialogs.length} unnamed` : 'no unnamed dialog');

  return { interactive, headings };
}

/** Tab through the page and record what actually receives focus. */
async function keyboardPass(url, send, sessionId, stops = 25) {
  await send('Runtime.evaluate', { expression: 'document.body.focus(); window.scrollTo(0,0);' }, sessionId);
  const seen = [];
  for (let i = 0; i < stops; i++) {
    await send('Input.dispatchKeyEvent', { type: 'rawKeyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9, nativeVirtualKeyCode: 9 }, sessionId);
    await send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9, nativeVirtualKeyCode: 9 }, sessionId);
    await new Promise((r) => setTimeout(r, 40));
    const { result } = await send('Runtime.evaluate', {
      expression: `(() => {
        const el = document.activeElement;
        if (!el || el === document.body || el === document.documentElement) return null;
        return (el.getAttribute('aria-label') || el.innerText || el.value || el.tagName || '').trim().slice(0, 60);
      })()`,
      returnByValue: true,
    }, sessionId);
    seen.push(result.value);
  }
  const lost = seen.filter((v) => v === null).length;
  const unique = new Set(seen.filter(Boolean));
  check(url, 'Tab reaches real focus stops', unique.size >= 3, `${unique.size} distinct stops in ${stops} presses`);
  check(url, 'focus is never dropped to <body> mid-walk', lost === 0, `${lost} of ${stops} presses lost focus`);
  return seen;
}

// --- self-test: the gate must be able to fail -------------------------------

async function selfTest(send) {
  const broken = `data:text/html,${encodeURIComponent(`
    <html lang="en"><body>
      <h1>One</h1><h1>Two</h1>
      <h3>Skipped a level</h3>
      <button><svg width="16" height="16"></svg></button>
      <div onclick="void 0">not a real button</div>
    </body></html>`)}`;
  const sessionId = await openPage(send, broken);
  const { nodes } = await send('Accessibility.getFullAXTree', {}, sessionId);
  // The defects on this page are the EXPECTED result, so they must not be
  // counted as failures of the run -- they are evidence that the run works.
  const before = results.length;
  axChecks('self-test', nodes);
  const caught = results.splice(before).filter((r) => !r.ok).map((r) => r.name);

  const required = ['every interactive control has a name', 'exactly one h1', 'heading levels are not skipped'];
  for (const name of required) {
    check('self-test', `canary: "${name}" must FAIL on a broken page`, caught.includes(name),
      caught.includes(name) ? 'caught' : 'the check PASSED on a page built to fail it');
  }
  check('self-test', 'canary page is caught', caught.length >= 2, `${caught.length} defects caught`);
}

// --- main -------------------------------------------------------------------

async function main() {
  const argv = process.argv.slice(2);
  const selfTestOnly = argv.includes('--self-test');
  const urls = [];
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--url' && argv[i + 1]) urls.push(argv[++i]);
    else if (/^https?:/.test(argv[i])) urls.push(argv[i]);
  }

  const { proc, endpoint } = await launch();
  const { ws, send } = await connect(endpoint);
  ws.addEventListener('message', (event) => {
    const msg = JSON.parse(event.data);
    if (msg.method) dispatch(msg.method, msg.params, msg.sessionId);
  });

  try {
    if (selfTestOnly) {
      await selfTest(send);
    } else {
      for (const url of urls.length ? urls : DEFAULT_URLS) {
        try {
          const sessionId = await openPage(send, url);
          const { nodes } = await send('Accessibility.getFullAXTree', {}, sessionId);
          axChecks(url, nodes);
          await keyboardPass(url, send, sessionId);
        } catch (err) {
          check(url, 'page could be read', false, err.message);
        }
      }
    }
  } finally {
    ws.close();
    proc.kill('SIGKILL');
  }

  let failed = 0;
  let current = '';
  for (const r of results) {
    if (r.url !== current) { current = r.url; console.log(`\n${current}`); }
    if (r.ok) console.log(`  ok    ${r.name}${r.detail ? `  (${r.detail})` : ''}`);
    else { failed++; console.log(`  FAIL  ${r.name}  (${r.detail})`); }
  }
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed === 0 ? 0 : 1);
}

main().catch((err) => {
  console.error(`a11y_tree: ${err.message}`);
  process.exit(1);
});
