// The reader of platforms/web/www/test-tape.js on the shared tapes (make.py).
//   node tests/unit/tapes/read.mjs
import { readFileSync, readdirSync } from 'node:fs';
import assert from 'node:assert/strict';

const web = (name) => readFileSync(new URL(`../../../platforms/web/www/${name}`, import.meta.url), 'utf8');
const window = {};
const sessionStorage = { getItem: () => null, removeItem() {} };
new Function('window', 'sessionStorage', 'WebAssembly', `${web('tape.js')}\n${web('test-tape.js')}`)(window, sessionStorage, {});
const { parse } = window.testTape;

const hex = (bytes) => Buffer.from(bytes).toString('hex') || '-';
const pad = (n) => n.toString(16).padStart(8, '0');
function listing(bytes) {
  const t = parse(new Uint8Array(bytes));
  if (typeof t === 'string') return `${t.split(',')[0].replace(/^tape /, '')}\n`;
  const lines = [`head ${hex(Buffer.from(t.host))} ${hex(Buffer.from(t.code))} ${t.holds} ${hex(Buffer.from(t.flags))}`];
  for (const r of t.records) {
    if (r.tag === 0) {
      const words = Array.from(r.block, (w, i) => (w ? `${i}=${w.toString(16)}` : '')).filter(Boolean);
      lines.push(`turn ${r.turn} ${r.arrival ? 'arrival' : 'vsync'} ${r.words} ${pad(r.hash)} ${words.join(' ')} | ${r.lists.map(hex).join(' ')}`);
    } else if (r.tag === 128) lines.push(`ask ${r.number} ${r.kind}`);
    else if (r.tag === 130) lines.push('page');
    else lines.push(`answer ${r.number} ${r.status} ${r.form ? `${['', 'both', 'taped'][r.form]} ${r.num} ${hex(Buffer.from(r.text))} ${hex(r.body)}` : `own ${pad(r.hash)}`}`);
  }
  return [...lines, t.end, ''].join('\n');
}

const names = readdirSync(new URL('.', import.meta.url)).filter((f) => f.endsWith('.tape'));
for (const name of names) {
  assert.equal(listing(readFileSync(new URL(name, import.meta.url))), readFileSync(new URL(name.replace('.tape', '.txt'), import.meta.url), 'utf8'), name);
}
console.log(`tapes: test-tape.js reads ${names.length}`);
