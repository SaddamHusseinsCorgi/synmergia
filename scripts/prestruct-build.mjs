/**
 * scripts/prestruct-build.mjs — run the published prestruct pipeline.
 *
 * `prestruct build` owns validate -> vite build -> inject-brand -> prerender
 * -> audit (no postBuild hooks are configured; route noindex is prestruct's
 * since 1.6.0, and assertNoindex() below re-checks it so a regression in a
 * future ^1.x fails the build instead of shipping an indexable /admin).
 *
 * The raw Godot shell under dist/game/index.html is not a prerendered page, so
 * the Vite copy plugin defers it while prestruct runs; we copy it in after the
 * audit, exactly as the plugin would during a plain `vite build`.
 */
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath, pathToFileURL } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(import.meta.url);
const prestructPackage = require.resolve('prestruct/package.json');
const prestructCli = path.join(path.dirname(prestructPackage), 'bin', 'cli.mjs');

const result = spawnSync(process.execPath, [prestructCli, 'build'], {
  cwd: ROOT,
  stdio: 'inherit',
  env: { ...process.env, PRESTRUCT_BUILD: '1' },
});

if (result.error) {
  console.error('[prestruct-build] failed to start:', result.error.message);
  process.exit(1);
}
if (result.status !== 0) process.exit(result.status ?? 1);

await assertNoindex();
copyGodotWebToDist();

// Every `noindex: true` route must carry exactly one robots meta, and it must
// say noindex; the route's URL must be absent from sitemap.xml. prestruct owns
// both; this is the receipt that it did (its own audit only warns on the
// sitemap half and never checks the meta against the config).
async function assertNoindex() {
  const { default: config } = await import(pathToFileURL(path.join(ROOT, 'ssr.config.js')).href);
  const dist = path.join(ROOT, 'dist');
  const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const base = String(config.siteUrl ?? '').replace(/\/+$/, '');
  const sitemapPath = path.join(dist, 'sitemap.xml');
  const sitemap = fs.existsSync(sitemapPath) ? fs.readFileSync(sitemapPath, 'utf8') : null;
  if (sitemap === null) console.log('[prestruct-build] noindex: no dist/sitemap.xml, sitemap half skipped');
  const problems = [];
  let checked = 0;
  for (const route of config.routes ?? []) {
    if (route.noindex !== true && route.meta?.noindex !== true) continue;
    checked++;
    const rel = route.path.replace(/^\/+|\/+$/g, '');
    const html = path.join(dist, rel, 'index.html');
    if (!fs.existsSync(html)) {
      problems.push(`${route.path}: ${path.relative(ROOT, html)} missing`);
    } else {
      const doc = fs.readFileSync(html, 'utf8').replace(/<!--[\s\S]*?-->/g, '');
      const robots = doc.match(/<meta\b[^>]*\bname=["']robots["'][^>]*>/gi) ?? [];
      if (robots.length !== 1) {
        problems.push(`${route.path}: expected 1 robots meta, found ${robots.length}`);
      } else if (!/\bcontent=["'][^"']*\bnoindex\b/i.test(robots[0])) {
        problems.push(`${route.path}: robots meta lacks noindex`);
      }
    }
    if (sitemap !== null) {
      const url = base + '/' + rel;
      const loc = new RegExp(`<loc>\\s*${esc(url.replace(/\/$/, ''))}/?\\s*</loc>`);
      if (loc.test(sitemap)) problems.push(`${route.path}: listed in sitemap.xml`);
    }
  }
  if (problems.length > 0) {
    for (const p of problems) console.error(`[prestruct-build] noindex: ${p}`);
    process.exit(1);
  }
  console.log(`[prestruct-build] noindex: ${checked} route(s) verified`);
}

function copyGodotWebToDist() {
  const srcDir = path.join(ROOT, 'web');
  const destDir = path.join(ROOT, 'dist', 'game');
  if (!fs.existsSync(srcDir)) return;

  const MAX_FILE = 25 * 1024 * 1024; // Cloudflare Pages per-file cap
  fs.cpSync(srcDir, destDir, { recursive: true });

  const excluded = [];
  const audit = (dir) => {
    for (const f of fs.readdirSync(dir)) {
      const p = path.join(dir, f);
      if (fs.statSync(p).isDirectory()) {
        audit(p);
      } else if (fs.statSync(p).size > MAX_FILE) {
        excluded.push(
          path.relative(destDir, p) + ' (' + (fs.statSync(p).size / 1048576).toFixed(1) + ' MiB)'
        );
        fs.rmSync(p);
      }
    }
  };
  audit(destDir);

  for (const name of excluded) {
    console.log(
      `[copy-godot-web] EXCLUDED >25MiB: ${name} -> served from R2 via functions/game/`
    );
  }
  if (excluded.length > 0) {
    fs.writeFileSync(path.join(destDir, '_oversize.txt'), excluded.join('\n') + '\n');
  }
  console.log(`[copy-godot-web] web/ -> dist/game/ (${fs.readdirSync(destDir).length} entries)`);
}
