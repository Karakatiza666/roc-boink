// Strip the comments and the indentation of a JavaScript file: the release runtime.js and its
// add-ons (docs/BOINK_CONSOLIDATE.md SJ1, user decision 2026-12-04). A tokenizer, not a pattern over lines: strings, regular expression
// literals and template literals (with `${...}` nested to any depth) are read as the language
// reads them, so text in them that looks like a comment stays.
//
//   node scripts/strip-js-comments.mjs IN OUT     write IN without its comments and indentation to OUT
//
// A `/` is a regular expression where an expression may start, else division: the token before
// it decides, and for `)` and `}` the bracket that opened it (`if (...) /re/`, a block's `}`).
// Where that is not known (`/` after `++`, or after a `}` that may close an object or a block),
// the tool stops with an error rather than guess. So it strips correctly or not at all, and
// scripts/strip-js-comments.test.mjs checks its comment ranges against Babel's parser.
//
// Kept: `/*!` and `@license`/`@preserve` comments, `//# sourceMappingURL=` and `//# sourceURL=`
// lines, and a `#!` line. A line that holds only comments goes whole; a comment after code goes
// with the blanks before it. A block comment between tokens becomes a line break when it held
// one (automatic semicolon insertion reads it), a space when the tokens touch it, else nothing.
// The spaces and tabs at the start of a line go too, but not in a token of several lines (a template,
// a string with a line continuation, a kept comment). No line break goes with them.
// Then the output must give the same tokens as the input, less the comments, or the tool fails.
import { readFileSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';

const LT = /[\n\r\u2028\u2029]/;
const ID = /[\p{ID_Continue}$\u200c\u200d\\]/u;
const ID_START = /[\p{ID_Start}$_\\#]/u;
const NUM = /^(?:0[xXoObB][\da-fA-F_]+n?|(?:\d[\d_]*\.?[\d_]*|\.\d[\d_]*)(?:[eE][+-]?\d[\d_]*)?n?)/;
const PUNCT = ['>>>=', '...', '===', '!==', '**=', '<<=', '>>=', '>>>', '&&=', '||=', '??=', '=>', '==', '!=', '<=', '>=', '&&', '||', '??', '?.', '++', '--', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '**', '<<', '>>'];
// Names after which an expression starts (so a `/` is a regular expression).
const BEFORE_EXPR = new Set(['return', 'typeof', 'instanceof', 'in', 'new', 'delete', 'void', 'throw', 'case', 'do', 'else', 'yield', 'await', 'extends']);
// Tokens after which a `{` opens a block, and after which it opens an object literal.
const BLOCK_AFTER = new Set([';', '{', '}', 'else', 'do', 'try', 'finally', undefined]);
const OBJECT_AFTER = new Set(['=', '(', ',', '[', '?', '||', '&&', '??', '!', 'return', '${', '...', '+', '-', '==', '===', '!=', '!==']);

// tokenize SRC: [{ type, start, end }] with type name, num, str, regex, template, punct, comment
// (a template is cut at each `${` and `}`: `template` pieces, the code between them tokens).
export function tokenize(src) {
  const out = [], stack = [];
  let i = 0, prev = null, prevPrev = null; // the last two tokens that are not comments
  const fail = (what) => { throw new Error(`strip-js-comments: ${what} at offset ${i} (line ${src.slice(0, i).split('\n').length})`); };
  const push = (type, start, end) => {
    const t = { type, start, end, value: src.slice(start, end) };
    out.push(t);
    if (type !== 'comment') { prevPrev = prev; prev = t; }
  };
  // regexOk: true when a `/` here starts a regular expression, false for division, null unknown.
  const regexOk = () => {
    if (!prev) return true;
    switch (prev.type) {
      case 'num': case 'str': case 'regex': return false;
      case 'template': return prev.value.endsWith('${') ? true : false;
      case 'name':
        if (prevPrev?.value === '.' || prevPrev?.value === '?.') return false; // a property name
        return prev.value === 'of' ? null : BEFORE_EXPR.has(prev.value); // `of` may be a variable
    }
    if (prev.value === ']') return false;
    if (prev.value === ')' || prev.value === '}') return prev.after;
    if (prev.value === '++' || prev.value === '--') return null;
    return true;
  };
  // template: read template text from i (after `` ` `` or a `}` of `${`) to `` ` `` or `${`.
  const template = (start) => {
    for (;;) {
      if (i >= src.length) fail('unterminated template literal');
      const c = src[i];
      if (c === '\\') i += 2;
      else if (c === '`') { i++; return push('template', start, i); }
      else if (c === '$' && src[i + 1] === '{') { i += 2; stack.push({ open: '${' }); return push('template', start, i); }
      else i++;
    }
  };
  while (i < src.length) {
    const c = src[i], start = i;
    if (/\s/.test(c)) { i++; continue; }
    if (i === 0 && src.startsWith('#!')) { while (i < src.length && !LT.test(src[i])) i++; push('comment', start, i); continue; }
    if (c === '/' && src[i + 1] === '/') { while (i < src.length && !LT.test(src[i])) i++; push('comment', start, i); continue; }
    if (c === '/' && src[i + 1] === '*') {
      const e = src.indexOf('*/', i + 2);
      if (e < 0) fail('unterminated block comment');
      i = e + 2; push('comment', start, i); continue;
    }
    if (c === '/') {
      const ok = regexOk();
      if (ok === null) fail(`a / after "${prev.value}" (division or a regular expression is not known)`);
      if (ok) {
        let cls = false;
        for (i++; ; i++) {
          if (i >= src.length || LT.test(src[i])) fail('unterminated regular expression');
          if (src[i] === '\\') i++;
          else if (src[i] === '[') cls = true;
          else if (src[i] === ']') cls = false;
          else if (src[i] === '/' && !cls) break;
        }
        for (i++; i < src.length && ID.test(src[i]); i++);
        push('regex', start, i); continue;
      }
    }
    if (c === "'" || c === '"') {
      for (i++; src[i] !== c; i++) {
        if (i >= src.length || src[i] === '\n' || src[i] === '\r') fail('unterminated string');
        if (src[i] === '\\') i += src[i + 1] === '\r' && src[i + 2] === '\n' ? 2 : 1;
      }
      i++; push('str', start, i); continue;
    }
    if (c === '`') { i++; template(start); continue; }
    const num = /[\d.]/.test(c) && NUM.exec(src.slice(i, i + 100));
    if (num) { i += num[0].length; push('num', start, i); continue; }
    if (ID_START.test(c) || c.charCodeAt(0) >= 0xd800) {
      for (i++; i < src.length && (ID.test(src[i]) || src.charCodeAt(i) >= 0xd800); i++);
      push('name', start, i); continue;
    }
    if (c === '}' && stack.at(-1)?.open === '${') { stack.pop(); i++; template(start); continue; }
    let p = PUNCT.find((q) => src.startsWith(q, i)) ?? c;
    if (p === '?.' && /\d/.test(src[i + 2] ?? '')) p = '?';
    const before = prev;
    i += p.length;
    if (p === '(') stack.push({ open: p, after: before?.type === 'name' && ['if', 'while', 'for', 'with'].includes(before.value) });
    else if (p === '[') stack.push({ open: p, after: false });
    else if (p === '{') {
      const k = before?.type === 'template' ? '${' : before?.value;
      stack.push({ open: p, after: BLOCK_AFTER.has(k) ? true : OBJECT_AFTER.has(k) ? false : null });
    } else if (p === ')' || p === ']' || p === '}') {
      const o = stack.pop();
      if (!o || o.open !== { ')': '(', ']': '[', '}': '{' }[p]) fail(`unbalanced ${p}`);
      push('punct', start, i);
      prev.after = o.after;
      continue;
    }
    push('punct', start, i);
  }
  if (stack.length) fail(`unclosed ${stack.at(-1).open}`);
  return out;
}

// kept COMMENT: a license comment, a source map or source URL line, a `#!` line.
const kept = (s) => s.startsWith('/*!') || s.startsWith('#!') || /@license|@preserve/.test(s) || /^\/\/[#@] source(MappingURL|URL)=/.test(s);

// comments SRC: the comments the strip removes, as [start, end] ranges.
export const comments = (src) => tokenize(src).filter((t) => t.type === 'comment' && !kept(t.value)).map((t) => [t.start, t.end]);

// dedent SRC (no comments but the kept ones): SRC without the spaces and tabs at the start of each
// line that is not inside a token.
function dedent(src) {
  let out = '', at = 0;
  for (const t of [...tokenize(src), { start: src.length, end: src.length }]) {
    // Only white space is between two tokens.
    const gap = src.slice(at, t.start);
    out += gap.replace(at ? /([\n\r\u2028\u2029])[ \t]+/g : /(^|[\n\r\u2028\u2029])[ \t]+/g, '$1') + src.slice(t.start, t.end);
    at = t.end;
  }
  return out;
}

// strip SRC: SRC without its comments (but the kept ones) and its indentation, the other tokens
// unchanged.
export function strip(src) {
  const cs = comments(src);
  const blank = (s) => /^[ \t\f\v\ufeff\u00a0]*$/.test(s);
  let out = '', at = 0;
  for (let k = 0; k < cs.length; ) {
    // A run: comments with only white space (line breaks too) between them.
    let [s, e] = cs[k++];
    while (k < cs.length && /^\s*$/.test(src.slice(e, cs[k][0]))) e = cs[k++][1];
    let ls = s; while (ls > 0 && !LT.test(src[ls - 1])) ls--;
    let le = e; while (le < src.length && !LT.test(src[le])) le++;
    const codeBefore = !blank(src.slice(ls, s)), codeAfter = !blank(src.slice(e, le));
    if (!codeBefore && !codeAfter) {
      // Only comments on these lines: the lines go, with the line break after them.
      out += src.slice(at, ls);
      at = src.startsWith('\r\n', le) ? le + 2 : Math.min(le + 1, src.length);
    } else if (!codeAfter) {
      // After code: the comment and the blanks before it; the line break stays.
      let b = s; while (b > ls && blank(src[b - 1])) b--;
      out += src.slice(at, b);
      at = le;
    } else {
      // Code after it on its last line.
      let a = e; while (a < le && blank(src[a])) a++;
      if (codeBefore && LT.test(src.slice(s, e))) {
        // Code on both sides of a line break in the comment: a line break, for ASI.
        let b = s; while (b > ls && blank(src[b - 1])) b--;
        out += src.slice(at, b) + '\n';
        at = a;
      } else {
        // A space where tokens touch the comment on both sides; else the blanks after it go.
        const spaced = s > 0 && /\s/.test(src[s - 1]);
        out += src.slice(at, s) + (spaced || !codeBefore ? '' : ' ');
        at = spaced || !codeBefore ? a : e;
      }
    }
  }
  out = dedent(out + src.slice(at));
  // The proof of the output: its tokens are the input's, less the comments that went.
  const sig = (s) => tokenize(s).filter((t) => t.type !== 'comment' || kept(t.value)).map((t) => t.type + ' ' + t.value);
  const a = sig(src), b = sig(out);
  if (a.length !== b.length || a.some((t, n) => t !== b[n])) throw new Error('strip-js-comments: the output does not give the tokens of the input');
  return out;
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? '').href) {
  const [inp, outp] = process.argv.slice(2);
  if (!inp || !outp) { console.error('usage: node scripts/strip-js-comments.mjs IN OUT'); process.exit(2); }
  try {
    writeFileSync(outp, strip(readFileSync(inp, 'utf8')));
  } catch (e) {
    console.error(e.message);
    process.exit(1);
  }
}
