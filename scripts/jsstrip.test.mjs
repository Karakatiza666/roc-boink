// `boink strip-js` (zig/boink/src/jsstrip.zig) gives the bytes of scripts/strip-js-comments.mjs,
// its reference: node --test scripts/jsstrip.test.mjs with BOINK=<boink> (zig build
// strip-js-test). Where the .mjs stops with an error, boink exits 1 and writes nothing.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { strip } from './strip-js-comments.mjs';
import { cases } from './strip-js-cases.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const www = path.join(root, 'platforms/web/www');
assert.ok(process.env.BOINK, 'BOINK names the boink to test');
const boink = path.resolve(process.env.BOINK);

// Beside the cases of the .mjs: what a port over bytes in place of UTF-16 can get wrong.
const more = [
  ['a shebang line', '#!/usr/bin/env node\nx(); // c\n'],
  ['a byte order mark', '\ufeff// c\nx(); /* d */\n'],
  ['names and strings with non-ASCII letters', 'const \u00e9t\u00e9 = "\u20ac \u{1f600}" / 2; // \u00fc\n\u{1d465} = a /* \u{1f600} */ + 1;\n'],
  ['U+2028 ends a line', 'a(); // c\u2028b(); /* d\u2028 */ c();\u2029// e\u2029f();\n'],
  ['other white space', 'a\u00a0// c\n\u3000/* d */\u3000\nb(); \u2003// e\nx = y /* f */\u2003+ z;\n'],
  ['?. before a digit', 'x = a?.5:.5; y = a?.b / 2; // c\n'],
  ['numbers', 'n = 0x1Fn / 1_000 / 1. / 1e+3 / .5e-2 / 10n; // c\n'],
  ['a regex with an escaped non-ASCII character and flags', 'r = /\\\u00e9[\u00e9/]\u{1f600}/gu; // c\n'],
  ['the other kept comments', '//@ sourceURL=a.js\n//# sourceMappingURL=b\n/** @preserve */\n// sourceURL=c\nx();\n'],
  ['other white space in the indentation', '  \u00a0 a();\n\t\u3000 b();\n \ufeff\tc();\n  '],
  ['no line break at the end', 'x(); // c'],
  ['only a comment', '/* c */'],
  ['empty', ''],
];
const broken = ['x++ / 2 // c\n', 'if (x) {}\n/a/.test(y)\n', 'for (const x of / 2 /) {}\n', 's = "a', 't = `a ${b', '/* a', 'r = /a', 'f(', '(]', 'a)'];

const work = mkdtempSync(path.join(tmpdir(), 'jsstrip-'));
test.after(() => rmSync(work, { recursive: true, force: true }));
let n = 0;
const run = (input) => {
  const out = path.join(work, `${n++}.out`);
  const r = spawnSync(boink, ['strip-js', input, out], { encoding: 'utf8' });
  return { status: r.status, stderr: r.stderr, out: existsSync(out) ? readFileSync(out) : null };
};
const same = (input, src, name) => {
  const r = run(input);
  assert.equal(r.status, 0, `${name}: ${r.stderr}`);
  assert.ok(r.out.equals(Buffer.from(strip(src))), `${name}: not the bytes of the .mjs:\n${JSON.stringify(r.out.toString())}\n${JSON.stringify(strip(src))}`);
};

test('the cases give the bytes of the .mjs', () => {
  for (const [name, src] of [...cases, ...more]) {
    const input = path.join(work, `${n++}.js`);
    writeFileSync(input, src);
    same(input, src, name);
  }
});

test('the files of platforms/web/www give the bytes of the .mjs', () => {
  const files = readdirSync(www).filter((f) => /\.m?js$/.test(f));
  assert.ok(files.includes('runtime.js'));
  for (const f of files) same(path.join(www, f), readFileSync(path.join(www, f), 'utf8'), f);
});

test('what stops the .mjs stops boink', () => {
  for (const src of broken) {
    assert.throws(() => strip(src), /strip-js-comments/);
    const input = path.join(work, `${n++}.js`);
    writeFileSync(input, src);
    const r = run(input);
    assert.equal(r.status, 1, `${JSON.stringify(src)}: ${r.stderr}`);
    assert.match(r.stderr, /^strip-js-comments: /);
    assert.equal(r.out, null);
  }
});
