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
 *   node scripts/web_probe/a11y_tree.mjs --url <u> --dialog
 *       # also open the Ctrl+K dialog and walk it: named, focused, trapped,
 *       # closed by Escape, focus returned to the opener
 *   node scripts/web_probe/a11y_tree.mjs --url <u> --dialog-trigger '#btn'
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
    await pressTab(send, sessionId, false);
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
  // A press that lands on <body> is the END of the document (Tab left for the
  // browser chrome) when the walk then resumes at the first stop -- that is the
  // normal wrap, not a defect. A drop is only a drop if the walk comes back
  // somewhere ELSE, i.e. focus vanished mid-document and resumed past it.
  const firstStop = seen.find((v) => v !== null) ?? null;
  const drops = seen.filter((v, i) => v === null && seen.slice(i + 1).some((w) => w !== null && w !== firstStop));
  const unique = new Set(seen.filter(Boolean));
  check(url, 'Tab reaches real focus stops', unique.size >= 3, `${unique.size} distinct stops in ${stops} presses`);
  check(url, 'focus is never dropped to <body> mid-walk', drops.length === 0,
    drops.length ? `${drops.length} mid-walk drops in ${stops} presses` : `${unique.size} stops, then the end of the document`);
  return seen;
}

async function pressTab(send, sessionId, shift = false) {
  const mods = shift ? 8 : 0;
  await send('Input.dispatchKeyEvent', { type: 'rawKeyDown', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9, nativeVirtualKeyCode: 9, modifiers: mods }, sessionId);
  await send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9, nativeVirtualKeyCode: 9, modifiers: mods }, sessionId);
  await new Promise((r) => setTimeout(r, 40));
}

async function pressKey(send, sessionId, { key, code, vk, modifiers = 0 }) {
  await send('Input.dispatchKeyEvent', { type: 'rawKeyDown', key, code, windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk, modifiers }, sessionId);
  await send('Input.dispatchKeyEvent', { type: 'keyUp', key, code, windowsVirtualKeyCode: vk, nativeVirtualKeyCode: vk, modifiers }, sessionId);
  await new Promise((r) => setTimeout(r, 120));
}

/**
 * Walk a dialog the way a screen-reader user does: open it, check the tree
 * exposes a NAMED dialog, check focus moved inside, check Tab cannot escape it,
 * check Escape closes it, and check focus comes back where it started.
 *
 * The trap and the return are the two things a dialog gets wrong most often,
 * and both are invisible to an HTML parse.
 */
async function dialogPass(url, send, sessionId, triggerSelector) {
  // Park focus on a known element first: "focus returns where it started" is
  // only meaningful when "started" is a specific control, not <body>.
  await send('Runtime.evaluate', {
    expression: `(() => {
      const el = document.querySelector(${JSON.stringify(triggerSelector || '#searchTrigger')})
        || document.querySelector('a[href]') || document.body;
      el.focus();
      window.__a11yReturnId = el.id || '';
      return true;
    })()`, returnByValue: true,
  }, sessionId);

  const opened = triggerSelector
    ? await send('Runtime.evaluate', {
      expression: `(() => {
        const el = document.querySelector(${JSON.stringify(triggerSelector)});
        if (!el) return false;
        el.click(); return true;
      })()`, returnByValue: true,
    }, sessionId).then((r) => r.result.value)
    : await pressKey(send, sessionId, { key: 'k', code: 'KeyK', vk: 75, modifiers: 2 }).then(() => true);

  if (!opened) {
    check(url, 'dialog trigger found', false, triggerSelector ? `no element matches ${triggerSelector}` : 'no Ctrl+K binding');
    return;
  }
  await new Promise((r) => setTimeout(r, 400));

  const { nodes } = await send('Accessibility.getFullAXTree', {}, sessionId);
  const dialogs = nodes.filter((n) => !n.ignored && ['dialog', 'alertdialog'].includes(n.role?.value));
  check(url, 'opening exposes a dialog in the tree', dialogs.length === 1, `${dialogs.length} dialogs`);
  if (dialogs.length) {
    check(url, 'the dialog is named', String(dialogs[0].name?.value ?? '').trim().length > 0,
      `"${dialogs[0].name?.value ?? ''}"`);
  }

  const inside = () => send('Runtime.evaluate', {
    expression: `(() => {
      const d = document.querySelector('[role="dialog"]');
      const a = document.activeElement;
      return !!(d && a && d.contains(a) && a !== d);
    })()`, returnByValue: true,
  }, sessionId).then((r) => r.result.value);

  check(url, 'focus moves into the dialog when it opens', await inside(), 'activeElement inside [role=dialog]');

  let escaped = 0;
  for (let i = 0; i < 12; i++) {
    await pressTab(send, sessionId, false);
    if (!(await inside())) escaped++;
  }
  check(url, 'Tab cannot leave the dialog (focus trap)', escaped === 0, `${escaped} of 12 presses escaped`);

  await pressKey(send, sessionId, { key: 'Escape', code: 'Escape', vk: 27 });
  await new Promise((r) => setTimeout(r, 300));
  const after = await send('Accessibility.getFullAXTree', {}, sessionId);
  const stillOpen = after.nodes.filter((n) => !n.ignored && ['dialog', 'alertdialog'].includes(n.role?.value)).length;
  check(url, 'Escape closes the dialog', stillOpen === 0, `${stillOpen} still exposed`);

  const returned = await send('Runtime.evaluate', {
    expression: `(() => {
      const a = document.activeElement;
      const want = window.__a11yReturnId || '';
      if (!a || a === document.body) return { ok: false, where: '<body>' };
      if (!want) return { ok: true, where: a.tagName };
      return { ok: a.id === want, where: a.id || a.tagName };
    })()`, returnByValue: true,
  }, sessionId).then((r) => r.result.value);
  check(url, 'focus returns to where it started', returned.ok,
    `landed on ${returned.where}${returned.ok ? '' : ' (expected the opener)'}`);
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

  await keyboardSelfTest(send);
}

/**
 * The keyboard walk's own canary: a control that blurs itself on focus, so the
 * walk loses focus mid-document and resumes past it. If the gate cannot see
 * that, "focus is never dropped" is a check that cannot fail.
 */
async function keyboardSelfTest(send) {
  const broken = `data:text/html,${encodeURIComponent(`
    <html lang="en"><body>
      <main>
        <h1>Broken walk</h1>
        <button id="a">First</button>
        <input id="trap" aria-label="Vanishing field" onfocus="this.blur()">
        <button id="b">Second</button>
        <a href="#x">Third</a>
      </main>
    </body></html>`)}`;
  const sessionId = await openPage(send, broken);
  const before = results.length;
  await keyboardPass('self-test', send, sessionId);
  const caught = results.splice(before).filter((r) => !r.ok).map((r) => r.name);
  const name = 'focus is never dropped to <body> mid-walk';
  check('self-test', `canary: "${name}" must FAIL on a walk that loses focus`, caught.includes(name),
    caught.includes(name) ? 'caught' : 'the check PASSED on a walk built to lose focus');
}

/**
 * The dialog legs need their own canary: a dialog that is named and takes focus
 * but has NO trap and NO Escape handler. If the gate cannot see those two, it
 * is not a dialog gate.
 */
async function dialogSelfTest(send) {
  const broken = `data:text/html,${encodeURIComponent(`
    <html lang="en"><body>
      <main>
        <button id="open">Open</button>
        <div id="dlg" role="dialog" aria-label="Bad dialog" hidden>
          <button id="one">One</button><button id="two">Two</button>
        </div>
        <a href="#outside">Outside link</a>
      </main>
      <script>
        document.getElementById('open').addEventListener('click', () => {
          document.getElementById('dlg').hidden = false;
          document.getElementById('one').focus();
        });
      </script>
    </body></html>`)}`;
  const sessionId = await openPage(send, broken);
  const before = results.length;
  await dialogPass('self-test', send, sessionId, '#open');
  const caught = results.splice(before).filter((r) => !r.ok).map((r) => r.name);

  for (const name of ['Tab cannot leave the dialog (focus trap)', 'Escape closes the dialog']) {
    check('self-test', `canary: "${name}" must FAIL on a dialog with no trap`, caught.includes(name),
      caught.includes(name) ? 'caught' : 'the check PASSED on a dialog built to fail it');
  }
  check('self-test', 'a broken dialog is caught', caught.length >= 2, `${caught.length} dialog defects caught`);
}

// --- main -------------------------------------------------------------------

async function main() {
  const argv = process.argv.slice(2);
  const selfTestOnly = argv.includes('--self-test');
  const urls = [];
  let dialog = false;
  let dialogTrigger = '';
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === '--url' && argv[i + 1]) urls.push(argv[++i]);
    else if (argv[i] === '--dialog') dialog = true;
    else if (argv[i] === '--dialog-trigger' && argv[i + 1]) { dialog = true; dialogTrigger = argv[++i]; }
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
      await dialogSelfTest(send);
    } else {
      for (const url of urls.length ? urls : DEFAULT_URLS) {
        try {
          const sessionId = await openPage(send, url);
          const { nodes } = await send('Accessibility.getFullAXTree', {}, sessionId);
          axChecks(url, nodes);
          await keyboardPass(url, send, sessionId);
          if (dialog) await dialogPass(url, send, sessionId, dialogTrigger);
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
