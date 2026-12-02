// test_r2_revalidate - the R2 Functions answer a still-valid revalidation with
// a 304 instead of streaming the whole object again.
//
// game.wasm carries a one-day TTL, so a returning player's browser
// revalidates it with If-None-Match. Both Functions used to ignore the header
// and send the full object (37 MiB raw, ~9.8 MB brotli) every time. They now
// pass the ETag to R2 as onlyIf.etagDoesNotMatch; a match comes back as
// metadata only and the Function answers 304 with the ETag and the cache law.
// Cloudflare weakens the ETag (W/"...") when it compresses, and the browser
// echoes that form, so the weak form must match too.
//
// The fake bucket below follows R2's contract: a failed precondition returns
// the object WITHOUT a body.
//
// Run: node --test scripts/web_probe/test_r2_revalidate.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { onRequest as wasmRequest } from '../../functions/game/game.wasm.js';
import { onRequest as pckRequest } from '../../functions/game/game.pck.js';
import { revalidationEtag } from '../../functions/r2-revalidate.js';

const BYTES = Uint8Array.from({ length: 100 }, (_, i) => i);
const ETAG = 'etag-1';

function fakeBucket(key) {
    const seen = [];
    return {
        seen,
        async get(name, opts) {
            seen.push(opts);
            if (name !== key) return null;
            const meta = { httpEtag: `"${ETAG}"`, etag: ETAG, size: BYTES.length };
            // R2 reports the requested range on the metadata too, body or not.
            if (opts && opts.range) meta.range = opts.range;
            const cond = opts && opts.onlyIf;
            if (cond && cond.etagDoesNotMatch === ETAG) return meta; // precondition failed: no body
            return { ...meta, body: new Blob([BYTES]).stream() };
        },
    };
}

let ipSeq = 0;
async function call(onRequest, key, path, headers = {}) {
    // A fresh client IP per call keeps the module-level rate limiter out of
    // the way; it is not what these tests are about.
    ipSeq += 1;
    const bucket = fakeBucket(key);
    const request = new Request('https://site.test' + path, {
        headers: { 'CF-Connecting-IP': '198.51.100.' + ipSeq, ...headers },
    });
    const res = await onRequest({ request, env: { R2_GAME_WASM: bucket } });
    const body = res.body ? new Uint8Array(await res.arrayBuffer()) : null;
    return { res, body, opts: bucket.seen[0] };
}

for (const [name, onRequest, key, path, cache] of [
    ['game.wasm', wasmRequest, 'game.wasm', '/game/game.wasm', /max-age=86400$/],
    ['game.pck?v=', pckRequest, 'game.pck', '/game/game.pck?v=abc', /immutable/],
    ['game.pck', pckRequest, 'game.pck', '/game/game.pck', /max-age=86400$/],
]) {
    test(`${name}: a plain GET still streams the whole object`, async () => {
        const { res, body, opts } = await call(onRequest, key, path);
        assert.equal(res.status, 200);
        assert.equal(body.length, BYTES.length);
        assert.equal(opts?.onlyIf, undefined, 'no precondition without If-None-Match');
    });

    test(`${name}: a matching If-None-Match answers 304 with no body`, async () => {
        const { res, body } = await call(onRequest, key, path, { 'If-None-Match': `"${ETAG}"` });
        assert.equal(res.status, 304);
        assert.ok(body === null || body.length === 0, 'a 304 carries no body');
        assert.equal(res.headers.get('etag'), `"${ETAG}"`);
        assert.match(res.headers.get('cache-control') || '', cache);
    });

    test(`${name}: the weak form Cloudflare hands out matches too`, async () => {
        const { res } = await call(onRequest, key, path, { 'If-None-Match': `W/"${ETAG}"` });
        assert.equal(res.status, 304);
    });

    test(`${name}: a ranged revalidation that matches answers 304, not an empty 206`, async () => {
        const { res, body } = await call(onRequest, key, path, {
            'If-None-Match': `"${ETAG}"`,
            Range: 'bytes=0-9',
        });
        assert.equal(res.status, 304);
        assert.ok(body === null || body.length === 0, 'a 304 carries no body');
        assert.match(res.headers.get('cache-control') || '', cache);
    });

    test(`${name}: a stale ETag gets the whole new object`, async () => {
        const { res, body } = await call(onRequest, key, path, { 'If-None-Match': '"etag-0"' });
        assert.equal(res.status, 200);
        assert.equal(body.length, BYTES.length);
    });
}

test('revalidationEtag reads the first validator, strips W/ and quotes, ignores *', () => {
    const req = (v) => new Request('https://site.test/', v === undefined ? {} : { headers: { 'If-None-Match': v } });
    assert.equal(revalidationEtag(req()), null);
    assert.equal(revalidationEtag(req('"abc"')), 'abc');
    assert.equal(revalidationEtag(req('W/"abc"')), 'abc');
    assert.equal(revalidationEtag(req('"abc", "def"')), 'abc');
    assert.equal(revalidationEtag(req('*')), null);
});
