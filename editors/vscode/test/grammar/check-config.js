// language-configuration.json parses, and every regex in it compiles (VS Code compiles them as
// JavaScript regular expressions); the folding and indentation patterns behave on a few lines.
"use strict";
const path = require("path");
const assert = require("assert");
const cfg = require(path.join(__dirname, "..", "..", "language-configuration.json"));

const re = (s) => new RegExp(s);
re(cfg.wordPattern);
const start = re(cfg.folding.markers.start);
const end = re(cfg.folding.markers.end);
const inc = re(cfg.indentationRules.increaseIndentPattern);
const dec = re(cfg.indentationRules.decreaseIndentPattern);
for (const rule of cfg.onEnterRules) {
  re(rule.beforeText);
  if (rule.afterText) re(rule.afterText);
}

let n = 0;
const check = (cond, msg) => { assert.ok(cond, msg); n++; };
check(start.test("{#if a}") && !start.test("{#if a}x{/if}"), "fold start: open block tag only");
check(start.test("\t<div class=\"a\">") && !start.test("<input a>") && !start.test("<br />") && !start.test("<p>x</p>"), "fold start: element open tag alone");
check(end.test("{/each}") && end.test("  </div>"), "fold end");
check(inc.test("{#each xs as x (x)}") && inc.test("{:else}") && inc.test("<ul>") && !inc.test("<Counter />") && !inc.test("{/if}"), "indent increase");
check(dec.test("{/if}") && dec.test("{:else}") && dec.test("</ul>") && !dec.test("{#if a}"), "indent decrease");
check("my_var-name!".match(re(cfg.wordPattern))[0] === "my_var-name!", "word pattern keeps _ - !");
check(cfg.comments.blockComment[0] === "<!--" && !cfg.comments.lineComment, "block comment only");
console.log(`language-configuration.json: ${n} checks passed`);
