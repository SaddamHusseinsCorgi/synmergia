// test_r2_revalidate - the R2 Functions answer a still-valid revalidation with
// a 304 instead of streaming the whole object again.
//
// game.wasm carries a one-day TTL, so a returning player's browser
// revalidates it with If-None-Match. Both Functions used to ignore the header
// and send the full object (37 MiB raw, ~9.8 MB brotli) every time. They now
// pass the ETag to R2 as onlyIf.etagDoesNotMatch; a match comes back as
// metadata only and the Function answers 304 with the ETag and the cache law.
// Cloudflare weakens the ETag (W/"...") when it compresses, and the browser
// echoes that form, so the weak form must match too. If-None-Match may also
// list several validators, or "*": any matching entry (and "*" on an existing
// object) is a 304, and a failed metadata lookup still sends the object.
//
// The fake bucket below follows R2's contract: a failed precondition returns
// the object WITHOUT a body, and head() returns metadata only.
//
// Run: node --test scripts/web_probe/test_r2_revalidate.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { onRequest as wasmRequest } from '../../functions/game/game.wasm.js';
import { onRequest as pckRequest } from '../../functions/game/game.pck.js';
import { revalidationEtags } from '../../functions/r2-revalidate.js';

const BYTES = Uint8Array.from({ length: 100 }, (_, i) => i);
const ETAG = 'etag-1';

function fakeBucket(key, { headThrows = false } = {}) {
    const seen = [];
    return {
        seen,
        heads: 0,
        async head(name) {
            this.heads += 1;
            if (headThrows) throw new Error('head failed');
            if (name !== key) return null;
            return { httpEtag: `"${ETAG}"`, etag: ETAG, size: BYTES.length };
        },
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
async function call(onRequest, key, path, headers = {}, bucketOpts = {}) {
    // A fresh client IP per call keeps the module-level rate limiter out of
    // the way; it is not what these tests are about.
    ipSeq += 1;
    const bucket = fakeBucket(key, bucketOpts);
    const request = new Request('https://site.test' + path, {
        headers: { 'CF-Connecting-IP': '198.51.100.' + ipSeq, ...headers },
    });
    const res = await onRequest({ request, env: { R2_GAME_WASM: bucket } });
    const body = res.body ? new Uint8Array(await res.arrayBuffer()) : null;
    return { res, body, opts: bucket.seen[0], heads: bucket.heads };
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

    test(`${name}: one validator goes straight to R2, with no metadata call`, async () => {
        const { res, heads } = await call(onRequest, key, path, { 'If-None-Match': `"${ETAG}"` });
        assert.equal(res.status, 304);
        assert.equal(heads, 0);
    });

    test(`${name}: a list answers 304 when a later entry matches (weak or strong)`, async () => {
        for (const inm of [`"etag-0", "${ETAG}"`, `W/"etag-0", W/"${ETAG}"`, `"etag-0",W/"${ETAG}"`]) {
            const { res, body } = await call(onRequest, key, path, { 'If-None-Match': inm });
            assert.equal(res.status, 304, inm);
            assert.ok(body === null || body.length === 0, 'a 304 carries no body');
            assert.equal(res.headers.get('etag'), `"${ETAG}"`);
            assert.match(res.headers.get('cache-control') || '', cache);
        }
    });

    test(`${name}: a list with no matching entry gets the whole object`, async () => {
        const { res, body, opts } = await call(onRequest, key, path, { 'If-None-Match': '"etag-0", W/"etag-2"' });
        assert.equal(res.status, 200);
        assert.equal(body.length, BYTES.length);
        assert.equal(opts?.onlyIf, undefined, 'no precondition when nothing matched');
    });

    test(`${name}: * matches the existing object`, async () => {
        const { res, body } = await call(onRequest, key, path, { 'If-None-Match': '*' });
        assert.equal(res.status, 304);
        assert.ok(body === null || body.length === 0, 'a 304 carries no body');
    });

    test(`${name}: a failed metadata lookup is fail-safe (whole object)`, async () => {
        const { res, body } = await call(onRequest, key, path, { 'If-None-Match': `"etag-0", "${ETAG}"` }, { headThrows: true });
        assert.equal(res.status, 200);
        assert.equal(body.length, BYTES.length);
    });

    test(`${name}: a stale ETag gets the whole new object`, async () => {
        const { res, body } = await call(onRequest, key, path, { 'If-None-Match': '"etag-0"' });
        assert.equal(res.status, 200);
        assert.equal(body.length, BYTES.length);
    });
}

test('revalidationEtags lists every validator, strips W/ and quotes, keeps *', () => {
    const req = (v) => new Request('https://site.test/', v === undefined ? {} : { headers: { 'If-None-Match': v } });
    assert.deepEqual(revalidationEtags(req()), []);
    assert.deepEqual(revalidationEtags(req('"abc"')), ['abc']);
    assert.deepEqual(revalidationEtags(req('W/"abc"')), ['abc']);
    assert.deepEqual(revalidationEtags(req('"abc", "def"')), ['abc', 'def']);
    assert.deepEqual(revalidationEtags(req('W/"abc",W/"def" , "ghi"')), ['abc', 'def', 'ghi']);
    assert.deepEqual(revalidationEtags(req('"a,b", "c"')), ['a,b', 'c']);
    assert.deepEqual(revalidationEtags(req('*')), ['*']);
    assert.deepEqual(revalidationEtags(req('abc')), ['abc']);
    assert.deepEqual(revalidationEtags(req(' , ')), []);
});

test('game.wasm: * on a missing object is a 404, not a 304', async () => {
    const { res } = await call(wasmRequest, 'other', '/game/game.wasm', { 'If-None-Match': '*' });
    assert.equal(res.status, 404);
});
