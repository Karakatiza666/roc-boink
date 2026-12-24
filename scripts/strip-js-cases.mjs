// The exact cases of the comment stripper, for scripts/strip-js-comments.test.mjs (the .mjs) and
// scripts/jsstrip.test.mjs (its port, zig/boink/src/jsstrip.zig).
// [name, input, output]
export const cases = [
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
