#!/usr/bin/env node
/**
 * a11y_pass - the repeatable half of issue #101.
 *
 * #101 asks for a real assistive-tech + keyboard pass on the live game, docs
 * and website. A human still has to listen to a screen reader; what a machine
 * CAN do is hold the structural invariants that make a screen reader work at
 * all, on the pages that actually ship. That is this file: it fetches each
 * surface and asserts the baseline the docs claim to have -- a skip link whose
 * target exists, landmarks, one h1, alt text, a language, current-page state,
 * and a reduced-motion block reachable from the page.
 *
 * Usage:
 *   node scripts/web_probe/a11y_pass.mjs
 *   node scripts/web_probe/a11y_pass.mjs https://synmergia.creadev.org/ ...
 *
 * Exit code 0 = every surface passes; 1 = at least one check failed (the
 * failing checks are listed with the surface they belong to).
 */

const DEFAULT_URLS = [
  'https://docs.creadev.org/synmergia/',
  'https://docs.creadev.org/synmergia/access/',
  'https://docs.creadev.org/synmergia/access/human/',
  'https://docs.creadev.org/synmergia/access/agents/',
  'https://docs.creadev.org/synmergia/access/gamestruct/',
  'https://synmergia.creadev.org/',
  'https://synmergia.creadev.org/opensource/',
  'https://synmergia.creadev.org/codex/',
];

const results = [];

function check(url, name, ok, detail = '') {
  results.push({ url, name, ok, detail });
}

async function fetchText(url) {
  const res = await fetch(url, { redirect: 'follow', headers: { 'user-agent': 'synmergia-a11y-pass' } });
  return { status: res.status, body: await res.text(), type: res.headers.get('content-type') || '' };
}

function count(html, re) {
  return (html.match(re) || []).length;
}

async function auditPage(url) {
  let page;
  try {
    page = await fetchText(url);
  } catch (err) {
    check(url, 'reachable', false, String(err));
    return;
  }
  check(url, 'HTTP 200', page.status === 200, `status ${page.status}`);
  const html = page.body;

  check(url, 'declares a language', /<html[^>]*\slang="[a-z]/i.test(html));
  check(url, 'one h1', count(html, /<h1[\s>]/gi) === 1, `${count(html, /<h1[\s>]/gi)} found`);
  check(url, 'main landmark', /<main[\s>]/i.test(html));

  const skipTag = (html.match(/<a\b[^>]*skip-link[^>]*>/i) || [])[0];
  const skipHref = skipTag && (skipTag.match(/href="#([^"]+)"/i) || [])[1];
  check(url, 'skip link', Boolean(skipHref), skipTag ? `target #${skipHref}` : 'no skip link');
  if (skipHref) {
    check(url, 'skip target exists', new RegExp(`id="${skipHref}"`, 'i').test(html), `#${skipHref}`);
  }

  const imgs = html.match(/<img\b[^>]*>/gi) || [];
  const noAlt = imgs.filter((tag) => !/\salt=/.test(tag));
  check(url, 'every img has alt', noAlt.length === 0, `${noAlt.length}/${imgs.length} missing`);

  // Current-page state: when the page IS one of the nav destinations, the nav
  // must say so (React Router's NavLink publishes aria-current). A page that no
  // nav links to cannot be marked current -- that is a navigation gap, not an
  // aria gap, and is reported as its own line.
  const norm = (v) => v.replace(/\/+$/, '') || '/';
  const path = norm(new URL(url).pathname);
  const navAnchors = (html.match(/<a\b[^>]*>/gi) || []).filter((tag) => {
    const href = (tag.match(/href="([^"]*)"/i) || [])[1];
    if (!href) return false;
    return norm(new URL(href, url).pathname) === path;
  });
  if (navAnchors.length === 0) {
    check(url, 'current page is in the nav', false, `${path} is not a nav destination`);
  } else {
    check(url, 'aria-current on the current link', navAnchors.some((tag) => /aria-current=/.test(tag)));
  }

  // Reduced motion may live in an inline <style> or in a linked stylesheet.
  let reducedMotion = /prefers-reduced-motion/i.test(html);
  if (!reducedMotion) {
    const links = [...html.matchAll(/<link[^>]+rel="stylesheet"[^>]+href="([^"]+)"/gi)].map((m) => m[1]);
    for (const href of links.slice(0, 6)) {
      try {
        const css = await fetchText(new URL(href, url).toString());
        if (/prefers-reduced-motion/i.test(css.body)) {
          reducedMotion = true;
          break;
        }
      } catch {
        /* a stylesheet that will not load is not this check's business */
      }
    }
  }
  check(url, 'honours prefers-reduced-motion', reducedMotion);
}

const urls = process.argv.slice(2).length ? process.argv.slice(2) : DEFAULT_URLS;
for (const url of urls) {
  await auditPage(url);
}

let failed = 0;
let currentUrl = '';
for (const r of results) {
  if (r.url !== currentUrl) {
    currentUrl = r.url;
    console.log(`\n${r.url}`);
  }
  if (!r.ok) failed += 1;
  const mark = r.ok ? 'PASS' : 'FAIL';
  console.log(`  ${mark} ${r.name}${r.detail ? ` (${r.detail})` : ''}`);
}

console.log(`\n${results.length - failed} passed, ${failed} failed across ${urls.length} surfaces`);
process.exit(failed === 0 ? 0 : 1);
