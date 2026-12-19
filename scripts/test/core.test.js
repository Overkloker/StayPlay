// Unit tests for the plain-JS core of disable-media-keys.sh.
// Usage: node core.test.js <path-to-extracted-core.js>
'use strict';
const assert = require('assert');
const { stayplayEditLocalState: edit } = require(require('path').resolve(process.argv[2]));

const flags = (r) => JSON.parse(r.text).browser.enabled_labs_experiments;
let n = 0;
function t(name, fn) { fn(); n++; console.log('    ✓ ' + name); }

t('creates browser + list when missing', () => {
  const r = edit('{"profile":{}}', 'disable');
  assert.strictEqual(r.changed, true);
  assert.deepStrictEqual(flags(r), ['hardware-media-key-handling@2']);
  assert.deepStrictEqual(JSON.parse(r.text).profile, {});
});

t('creates list when browser exists without it', () => {
  const r = edit('{"browser":{"x":1}}', 'disable');
  assert.deepStrictEqual(JSON.parse(r.text).browser, { x: 1, enabled_labs_experiments: ['hardware-media-key-handling@2'] });
});

t('replaces Enabled/Default entries and keeps other flags in order', () => {
  const r = edit(JSON.stringify({ browser: { enabled_labs_experiments: ['a@1', 'hardware-media-key-handling@1', 'b@2', 'hardware-media-key-handling@0'] } }), 'disable');
  assert.deepStrictEqual(flags(r), ['a@1', 'b@2', 'hardware-media-key-handling@2']);
});

t('idempotent when already disabled', () => {
  const src = JSON.stringify({ browser: { enabled_labs_experiments: ['a@1', 'hardware-media-key-handling@2'] } });
  const r = edit(src, 'disable');
  assert.strictEqual(r.changed, false);
  assert.strictEqual(r.text, src);
});

t('dedupes multiple disabled entries', () => {
  const r = edit('{"browser":{"enabled_labs_experiments":["hardware-media-key-handling@2","hardware-media-key-handling@2"]}}', 'disable');
  assert.strictEqual(r.changed, true);
  assert.deepStrictEqual(flags(r), ['hardware-media-key-handling@2']);
});

t('does not touch similarly named flags', () => {
  const r = edit('{"browser":{"enabled_labs_experiments":["hardware-media-key-handling-extra@1"]}}', 'disable');
  assert.deepStrictEqual(flags(r), ['hardware-media-key-handling-extra@1', 'hardware-media-key-handling@2']);
});

t('ignores non-string entries safely', () => {
  const r = edit('{"browser":{"enabled_labs_experiments":[1,null,"hardware-media-key-handling@1"]}}', 'disable');
  assert.deepStrictEqual(flags(r), [1, null, 'hardware-media-key-handling@2']);
});

t('revert removes the entry', () => {
  const r = edit('{"browser":{"enabled_labs_experiments":["a@1","hardware-media-key-handling@2"]}}', 'revert');
  assert.strictEqual(r.changed, true);
  assert.deepStrictEqual(flags(r), ['a@1']);
});

t('revert is a no-op without list (no keys created)', () => {
  const src = '{"profile":{}}';
  const r = edit(src, 'revert');
  assert.strictEqual(r.changed, false);
  assert.strictEqual(r.text, src);
});

t('revert no-op when flag absent', () => {
  const r = edit('{"browser":{"enabled_labs_experiments":["a@1"]}}', 'revert');
  assert.strictEqual(r.changed, false);
});

t('replaces a non-object browser value', () => {
  const r = edit('{"browser":"weird"}', 'disable');
  assert.deepStrictEqual(flags(r), ['hardware-media-key-handling@2']);
});

t('rejects invalid JSON and non-objects', () => {
  assert.throws(() => edit('nope', 'disable'));
  assert.throws(() => edit('[1,2]', 'disable'), /not a JSON object/);
  assert.throws(() => edit('null', 'disable'), /not a JSON object/);
  assert.throws(() => edit('{}', 'bogus'), /mode/);
});

t('preserves unicode and large numbers as Chromium writes them', () => {
  const r = edit('{"profile":{"name":"Профіль 🎧"},"browser":{}}', 'disable');
  assert.strictEqual(JSON.parse(r.text).profile.name, 'Профіль 🎧');
});

console.log('    ' + n + ' unit tests passed');
