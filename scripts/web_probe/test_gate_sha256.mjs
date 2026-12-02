// test_gate_sha256.mjs - the /play and /admin gate hash equals sha256sum.
//
// DEPLOY_WEB.md tells the operator to make the gate hash with
// `printf '<key>' | sha256sum`, i.e. over the key's UTF-8 bytes. The gate's
// hand-rolled sha256 (src/lib/gate.ts) must produce that same hex for every
// key, or the right key is rejected forever. It used to pack charCodeAt()
// UTF-16 units as bytes, so every non-ASCII key missed.
//
// Run: node --test scripts/web_probe/test_gate_sha256.mjs
//      (Node >= 22.18 imports the .ts directly by stripping its types)
import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { sha256 } from '../../src/lib/gate.ts';

const reference = (s) => createHash('sha256').update(s, 'utf8').digest('hex');

test('matches sha256sum for ASCII keys of every padding length', () => {
    // 0..200 bytes crosses the 55/56/64-byte padding boundaries twice.
    for (let n = 0; n <= 200; n++) {
        const key = 'k'.repeat(n);
        assert.equal(sha256(key), reference(key), `length ${n}`);
    }
});

test('matches sha256sum for non-ASCII keys (UTF-8 bytes)', () => {
    for (const key of ['café', 'Pässwort', 'ключ', 'key-€', '🔑 open', 'é'.repeat(40)]) {
        assert.equal(sha256(key), reference(key), JSON.stringify(key));
    }
});
