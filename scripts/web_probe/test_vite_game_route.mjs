// test_vite_game_route.mjs - the dev/preview /game/ route serves web/ and
// nothing outside it.
//
// vite.config.ts serves the raw Godot client from web/ under /game/ (and the
// legacy /web/) on BOTH the dev and the preview server, which listen on
// 0.0.0.0. The handler reads req.url, the raw request line, so a client that
// keeps its dot segments (`curl --path-as-is`) used to walk out of web/:
// `/game/../package.json` returned the repo's package.json and
// `/game/../../../../etc/passwd` returned the host's. This boots the real
// preview server from vite.config.ts and sends those raw paths.
//
// Run (from the repo root, after `bun install`):
//   node --test scripts/web_probe/test_vite_game_route.mjs
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { preview } from 'vite';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');

let server;
let port;
let dist;

before(async () => {
    // The handler resolves web/ against the cwd, exactly as `npm run dev` does.
    process.chdir(ROOT);
    dist = mkdtempSync(path.join(os.tmpdir(), 'syn-preview-'));
    writeFileSync(path.join(dist, 'index.html'), '<!doctype html><p>site shell</p>');
    server = await preview({
        root: ROOT,
        configFile: path.join(ROOT, 'vite.config.ts'),
        logLevel: 'silent',
        build: { outDir: dist },
        preview: { host: '127.0.0.1', port: 0, strictPort: true },
    });
    port = server.httpServer.address().port;
});

after(async () => {
    await new Promise((resolve) => server.httpServer.close(resolve));
    rmSync(dist, { recursive: true, force: true });
});

// http.request sends the path verbatim (no dot-segment removal), which is
// what an attacker's client does.
function rawGet(rawPath) {
    return new Promise((resolve, reject) => {
        const req = http.request({ host: '127.0.0.1', port, path: rawPath, method: 'GET' }, (res) => {
            const chunks = [];
            res.on('data', (c) => chunks.push(c));
            res.on('end', () => resolve({ status: res.statusCode, body: Buffer.concat(chunks).toString('utf8') }));
        });
        req.on('error', reject);
        req.end();
    });
}

test('/game/ still serves files from web/', async () => {
    const res = await rawGet('/game/game.pck.hash');
    assert.equal(res.status, 200);
    assert.equal(res.body, readFileSync(path.join(ROOT, 'web/game.pck.hash'), 'utf8'));
});

test('/game/../ cannot read the repo outside web/', async () => {
    const secret = readFileSync(path.join(ROOT, 'package.json'), 'utf8');
    for (const p of ['/game/../package.json', '/web/../package.json']) {
        const res = await rawGet(p);
        assert.notEqual(res.body, secret, `${p} leaked package.json`);
    }
});

test('/game/../../.. cannot read the host filesystem', async () => {
    const depth = '../'.repeat(ROOT.split(path.sep).length + 2);
    const res = await rawGet('/game/' + depth + 'etc/passwd');
    assert.doesNotMatch(res.body, /^root:/m, 'leaked /etc/passwd');
});
