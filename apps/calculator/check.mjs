// Node harness for the calculator: lifted pure continuations (inputs, select)
// and an effectful continuation whose HTTP reply is applied at reply time.
// Run from the repo root: node --test apps/calculator/check.mjs
import { readFileSync } from 'node:fs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { mount } from '../../platform/www/runtime.js';
import { El, fakeDom, find, htmlBare } from '../../platform/tests/fakedom.mjs';

const collect = (node, tag, out = []) => {
  if (node instanceof El) {
    if (node.tag === tag) out.push(node);
    for (const c of node.children) collect(c, tag, out);
  }
  return out;
};
const tick = () => new Promise((r) => setTimeout(r, 0));
const text = (root) => htmlBare(root).replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim();

let release;
globalThis.fetch = () => new Promise((resolve) => {
  release = () => resolve({ status: 200, headers: new Headers(), arrayBuffer: async () => new TextEncoder().encode('42').buffer });
});

const root = new El('#root');
await mount({ wasm: readFileSync('apps/calculator/www/app.wasm'), root, flags: '', dom: fakeDom });
const steps = [['initial', text(root), '+ - * = 0 fetch']];

const [left, right] = collect(root, 'input');
left.listeners.input({ target: { value: '7' } });
right.listeners.input({ target: { value: '5' } });
steps.push(['left and right lifted', text(root), '+ - * = 12 fetch']);

collect(root, 'select')[0].listeners.change({ target: { value: 'Mul' } });
steps.push(['select lifted', text(root), '+ - * = 35 fetch']);

find(root, 'fetch').listeners.click();
steps.push(['effectful handler sets loading', text(root), '+ - * = 35 fetch loading']);

// The reply arrives after the state changed again: it must apply to the new state.
left.listeners.input({ target: { value: '8' } });
release();
await tick(); await tick();
steps.push(['reply applied to the current state', text(root), '+ - * = 40 fetch 42']);

for (const [label, got, want] of steps) test(label, () => assert.strictEqual(got, want));
