// Tests of scripts/strip-js-comments.mjs (docs/BOINK_CONSOLIDATE.md SJ1): node --test
// scripts/strip-js-comments.test.mjs (zig build strip-js-test, part of test-node). The tricky
// inputs give their exact output; every input, and the JavaScript files of platforms/web/www,
// give the comment ranges of Babel's parser (the oracle: the Babel of Playwright in tools/).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync, readdirSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { strip, tokenize } from './strip-js-comments.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const www = path.join(root, 'platforms/web/www');

// [name, input, output]
const cases = [
  ['division, then a regular expression', 'a = b / c / d; e = /x/g.test(f) // c\n', 'a = b / c / d; e = /x/g.test(f)\n'],
  ['// and /* in strings', 'u = "http://x/*y*/" + \'//\' // c\n', 'u = "http://x/*y*/" + \'//\'\n'],
  ['an escaped quote in a string', 's = "a\\"//b" /* c */;\n', 's = "a\\"//b" ;\n'],
  ['// and /* in regular expressions', 'r = /\\/\\/x/; q = /a\\/*b/; p = /[/*]/; // c\n', 'r = /\\/\\/x/; q = /a\\/*b/; p = /[/*]/;\n'],
  ['comment-like text in a regex class', 'r = /[//]/.test(s) || /[\\]/*]+/.test(s);\n', 'r = /[//]/.test(s) || /[\\]/*]+/.test(s);\n'],
  ['/* and // in a template literal', 't = `/* not // a comment */`; // c\n', 't = `/* not // a comment */`;\n'],
  ['nested ${} in a template', 't = `a ${ `b ${ "/*" + `// ${x /* c */}` } */` } //`; // d\n', 't = `a ${ `b ${ "/*" + `// ${x }` } */` } //`;\n'],
  ['an object in ${}', 't = `${{ a: 1 }.a / 2}`; // c\n', 't = `${{ a: 1 }.a / 2}`;\n'],
  ['a regex after if (...)', 'if (x) /a\\/\\//.test(y); // c\nz = (x) / 2 / 3;\n', 'if (x) /a\\/\\//.test(y);\nz = (x) / 2 / 3;\n'],
  ['a regex after return and typeof', 'function f() { return /\\/*/.source; } // c\n', 'function f() { return /\\/*/.source; }\n'],
  ['division after a property named like a keyword', 'n = a.return / 2 / b.typeof; // c\n', 'n = a.return / 2 / b.typeof;\n'],
  ['division after ] and a number', 'n = a[0] / 2 / 1e-3 / 0x1e / .5; // c\n', 'n = a[0] / 2 / 1e-3 / 0x1e / .5;\n'],
  ['comment-only lines go whole', '// a\n  /* b\n   c */\nx(); // d\n\ty(); /* e */ /* f */\n', 'x();\n\ty();\n'],
  ['a block comment that holds a line break stays one (ASI)', 'a = b /* x\n */ c()\n', 'a = b\nc()\n'],
  ['tokens that touch a comment stay apart', 'a/**/in/**/b; c /* d */ + e\n', 'a in b; c + e\n'],
  ['a comment at the start of a line of code', '  /* a */ x();\n', '  x();\n'],
  ['CRLF line breaks', '// a\r\nx(); // b\r\ny();\r\n', 'x();\r\ny();\r\n'],
  ['kept: license and source map comments', '/*! lic */\n/* @license MIT */\nx(); // c\n//# sourceMappingURL=x.js.map\n', '/*! lic */\n/* @license MIT */\nx();\n//# sourceMappingURL=x.js.map\n'],
  ['private names, spread, optional chaining', 'class A { #p = 1; m(o) { return o?.a ?? [...o] / 2; } } // c\n', 'class A { #p = 1; m(o) { return o?.a ?? [...o] / 2; } }\n'],
  ['a string with a line continuation', 's = "a\\\n// b"; // c\n', 's = "a\\\n// b";\n'],
];

for (const [name, input, output] of cases) {
  test(name, () => assert.equal(strip(input), output));
}

test('a / that may be either stops the strip', () => {
  assert.throws(() => strip('x++ / 2 // c\n'), /not known/);
  assert.throws(() => strip('if (x) {}\n/a/.test(y)\n'), /not known/);
  assert.throws(() => strip('for (const x of / 2 /) {}\n'), /not known/);
});

test('broken input stops the strip', () => {
  for (const s of ['s = "a', 't = `a ${b', '/* a', 'r = /a', 'f(']) assert.throws(() => strip(s), /strip-js-comments/);
});

// The JavaScript files of platforms/web/www, and runtime.js first.
const files = readdirSync(www).filter((f) => /\.m?js$/.test(f)).map((f) => path.join(www, f));

test('runtime.js: no added or changed line, the dev start line kept, valid, a fixed point', () => {
  const src = readFileSync(path.join(www, 'runtime.js'), 'utf8');
  const out = strip(src);
  assert.ok(out.length < src.length);
  // Every line of the output is a line of the input, in order (runtime.js has no comment after code).
  const lines = src.split('\n');
  let k = 0;
  for (const l of out.split('\n')) {
    while (k < lines.length && lines[k] !== l) k++;
    assert.ok(k++ < lines.length, `a line not in runtime.js: ${l}`);
  }
  // dev.mjs puts the kept model before this line (a check bundle's runtime.js, never this file).
  assert.ok(out.includes('  guarded(() => x.start(fp, fl, hydrating));\n'));
  assert.equal(strip(out), out);
  assert.equal(tokenize(out).filter((t) => t.type === 'comment').length, 0);
  const r = spawnSync(process.execPath, ['--input-type=module', '--check'], { input: out, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
});

// The oracle: Babel's parser, as Playwright (tools/playwright, scripts/fetch-tools.sh) bundles
// it. Its path is here only. Without Playwright in tools/ the test skips and prints the line
// "skipped (not passed): ...", which scripts/ci.sh puts in the note of the step (test-node) and
// which fails the step with RELEASE_GATE=1; with it, a bundle that moved or lost babelParse fails
// the test.
const PLAYWRIGHT = path.join(root, 'tools/playwright/node_modules/playwright');
const BABEL = path.join(PLAYWRIGHT, 'lib/transform/babelBundle.js');
function babel() {
  if (!existsSync(path.join(PLAYWRIGHT, 'package.json'))) return null;
  if (!existsSync(BABEL)) throw new Error(`the Babel oracle moved: no ${BABEL} in Playwright ${JSON.parse(readFileSync(path.join(PLAYWRIGHT, 'package.json'), 'utf8')).version}: update BABEL in scripts/strip-js-comments.test.mjs`);
  const { babelParse } = createRequire(import.meta.url)(BABEL);
  if (typeof babelParse !== 'function') throw new Error(`the Babel oracle moved: ${BABEL} has no babelParse: update scripts/strip-js-comments.test.mjs`);
  return (src) => babelParse(src, 'oracle.mjs', true).comments.map((c) => [c.start, c.end]);
}

test('the comment ranges are Babel\'s', (t) => {
  const parse = babel();
  if (!parse) {
    console.error('strip-js-comments.test: skipped (not passed): the Babel oracle case, no Playwright in tools/ (scripts/fetch-tools.sh)');
    return t.skip('no Playwright in tools/');
  }
  const ours = (src) => tokenize(src).filter((x) => x.type === 'comment').map((x) => [x.start, x.end]);
  for (const [name, input] of cases) assert.deepEqual(ours(input), parse(input), name);
  for (const f of files) {
    const src = readFileSync(f, 'utf8');
    assert.deepEqual(ours(src), parse(src), f);
    assert.deepEqual(parse(strip(src)), [], `${f}: Babel finds a comment in the output`);
  }
});

// Mutants of the stripper, each killed by the cases above: the stripper's source with OLD made
// NEW (once), loaded as a module of its own, must fail a case.
const mutants = [
  ['a string ends at // (its text eaten as a comment)', 'for (i++; src[i] !== c; i++) {', "for (i++; src[i] !== c && !src.startsWith('//', i); i++) {"],
  ['a regex class is not read (a / in it ends the regex)', "else if (src[i] === '[') cls = true;", ''],
  ['a template reads no ${', "else if (c === '$' && src[i + 1] === '{')", 'else if (false)'],
];
for (const [what, old, neu] of mutants) {
  test(`mutant killed: ${what}`, async () => {
    const src = readFileSync(path.join(root, 'scripts/strip-js-comments.mjs'), 'utf8');
    assert.equal(src.split(old).length, 2, `the mutant does not apply (strip-js-comments.mjs changed): ${old}`);
    const m = await import('data:text/javascript;base64,' + Buffer.from(src.replace(old, neu)).toString('base64'));
    const failed = cases.filter(([, input, output]) => {
      try {
        return m.strip(input) !== output;
      } catch {
        return true;
      }
    });
    assert.ok(failed.length > 0, `the mutant (${what}) passes every case`);
  });
}

// Web.single (RT16c, zig/boink/src/site.zig `makeSingle`) turns runtime.js and each add-on of
// platforms/web/www into code of one inline module: the `export` keywords go and an add-on
// becomes a function that returns what it exported. That works for a file of this shape only,
// and boink answers any other with WEB SINGLE, so a release file of another shape fails here
// first: no `import` (a name token `import`, which also covers `import(` and `import.meta`),
// each `export` at the start of a line and `export [async] function|const|let|class NAME`, and no
// script tag in the text.
const exportsOf = (src) => {
  const text = strip(src);
  const toks = tokenize(text).filter((t) => t.type !== 'comment');
  assert.equal(toks.filter((t) => t.type === 'name' && t.value === 'import').length, 0, 'an import');
  const found = [];
  toks.forEach((t, k) => {
    if (t.type !== 'name' || t.value !== 'export') return;
    assert.ok(t.start === 0 || text[t.start - 1] === '\n', `an export not at the start of a line (offset ${t.start})`);
    const at = toks[k + 1].value === 'async' ? k + 2 : k + 1;
    assert.ok(['function', 'const', 'let', 'class'].includes(toks[at].value), `export ${toks[at].value}: not a declaration`);
    found.push(toks[at + 1].value);
  });
  assert.ok(!/<\/?script/i.test(text), 'a script tag in the text of an inline module');
  return found;
};

test('runtime.js has the export shape of Web.single: only `export async function mount`', () => {
  assert.deepEqual(exportsOf(readFileSync(path.join(www, 'runtime.js'), 'utf8')), ['mount']);
});

test('the add-ons (router.js, pointer.js, stream.js, locks.js, gpu.js, jobs.js) have the add-on shape of Web.single: no import, declared exports', () => {
  assert.deepEqual(exportsOf(readFileSync(path.join(www, 'router.js'), 'utf8')), ['leave', 'router']);
  assert.deepEqual(exportsOf(readFileSync(path.join(www, 'pointer.js'), 'utf8')), ['pointer']);
  assert.deepEqual(exportsOf(readFileSync(path.join(www, 'stream.js'), 'utf8')), ['stream']);
  assert.deepEqual(exportsOf(readFileSync(path.join(www, 'locks.js'), 'utf8')), ['locks']);
  assert.deepEqual(exportsOf(readFileSync(path.join(www, 'gpu.js'), 'utf8')), ['gpu', 'gpuStats']);
  assert.deepEqual(exportsOf(readFileSync(path.join(www, 'jobs.js'), 'utf8')), ['jobs', 'jobStats']);
  // Any other add-on of the platform is checked too: a new file must have the shape.
  for (const f of readdirSync(www).filter((f) => /^(router|pointer|stream)\.js$/.test(f))) assert.ok(exportsOf(readFileSync(path.join(www, f), 'utf8')).length > 0, f);
});

test('the shape check refuses another shape', () => {
  assert.throws(() => exportsOf('import x from "./x.js";\nexport function f() {}\n'), /an import/);
  assert.throws(() => exportsOf('const a = 1;\nexport { a };\n'), /not a declaration/);
  assert.throws(() => exportsOf('export default function f() {}\n'), /not a declaration/);
  assert.throws(() => exportsOf('const a = 1; export const b = 2;\n'), /start of a line/);
  assert.throws(() => exportsOf('export function f() { return "</script>"; }\n'), /script tag/);
});
