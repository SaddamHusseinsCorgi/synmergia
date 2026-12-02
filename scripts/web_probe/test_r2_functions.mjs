// test_r2_functions.mjs - the Pages Functions that stream game.wasm and
// game.pck from R2 answer a Range request with a 206 partial body.
//
// Both functions used to build the Response and then assign `out.status = 206`.
// Response.status is a read-only getter, so in an ES module (strict mode) the
// assignment throws a TypeError and every Range request became a 500. The
// fake bucket below resolves a range the way R2 reports it back
// (object.range = { offset, length }); nothing here touches Cloudflare.
//
// Run: node --test scripts/web_probe/test_r2_functions.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { onRequest as wasmRequest } from '../../functions/game/game.wasm.js';
import { onRequest as pckRequest } from '../../functions/game/game.pck.js';

const BYTES = Uint8Array.from({ length: 100 }, (_, i) => i);

function fakeBucket(key) {
    return {
        async get(name, opts) {
            if (name !== key) return null;
            const r = opts && opts.range;
            let offset = 0;
            let length = BYTES.length;
            if (r) {
                offset = r.suffix !== undefined ? BYTES.length - r.suffix : r.offset;
                length = r.length !== undefined ? r.length : BYTES.length - offset;
            }
            return {
                body: new Blob([BYTES.slice(offset, offset + length)]).stream(),
                httpEtag: '"etag-1"',
                size: BYTES.length,
                range: r ? { offset, length } : undefined,
            };
        },
    };
}

let ipSeq = 0;
function call(onRequest, key, path, headers = {}) {
    // A fresh client IP per call keeps the module-level rate limiter out of
    // the way; it is not what these tests are about.
    ipSeq += 1;
    const request = new Request('https://site.test' + path, {
        headers: { 'CF-Connecting-IP': '198.51.100.' + ipSeq, ...headers },
    });
    return onRequest({ request, env: { R2_GAME_WASM: fakeBucket(key) } });
}

for (const [name, onRequest, key, path] of [
    ['game.wasm', wasmRequest, 'game.wasm', '/game/game.wasm'],
    ['game.pck', pckRequest, 'game.pck', '/game/game.pck?v=abc'],
]) {
    test(`${name}: a bounded Range answers 206 with exactly those bytes`, async () => {
        const res = await call(onRequest, key, path, { range: 'bytes=10-19' });
        assert.equal(res.status, 206);
        assert.equal(res.headers.get('content-range'), 'bytes 10-19/100');
        assert.deepEqual(new Uint8Array(await res.arrayBuffer()), BYTES.slice(10, 20));
    });

    test(`${name}: an open-ended Range answers 206 to the end of the object`, async () => {
        const res = await call(onRequest, key, path, { range: 'bytes=90-' });
        assert.equal(res.status, 206);
        assert.equal(res.headers.get('content-range'), 'bytes 90-99/100');
        assert.equal((await res.arrayBuffer()).byteLength, 10);
    });

    test(`${name}: no Range answers 200 with the whole object`, async () => {
        const res = await call(onRequest, key, path);
        assert.equal(res.status, 200);
        assert.equal(res.headers.get('content-range'), null);
        assert.equal((await res.arrayBuffer()).byteLength, BYTES.length);
        assert.match(res.headers.get('cache-control') || '', /max-age=/);
    });
}
