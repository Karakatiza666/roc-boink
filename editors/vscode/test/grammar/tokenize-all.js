// Tokenize .boink files with the extension's grammars (vscode-textmate + vscode-oniguruma)
// and fail when a file ends with an open scope (stuck inside a hole, a block tag, a tag or
// a script), which means a rule did not close where the template does.
//
//   node test/grammar/tokenize-all.js [--dump] FILE_OR_DIR...
//
// Needs vscode-textmate and vscode-oniguruma: GRAMMAR_TOOLS is the directory they are
// installed under (default .tmp/grammar-tools; scripts/test-grammar.sh sets it).
"use strict";
const fs = require("fs");
const path = require("path");
const { createRequire } = require("module");

const root = path.resolve(__dirname, "..", "..");
const tools = path.resolve(process.env.GRAMMAR_TOOLS || path.join(root, ".tmp", "grammar-tools"));
const req = createRequire(path.join(tools, "noop.js"));
const vsctm = req("vscode-textmate");
const onig = req("vscode-oniguruma");

const MAX_LINES = 20000; // a file longer than this is reported, not tokenized
const LINE_TIME_MS = 2000; // a line that takes longer fails the run

const files = {
  "text.html.boink": path.join(root, "syntaxes", "boink.tmLanguage.json"),
  "source.roc.boink": path.join(root, "syntaxes", "roc.tmLanguage.json"),
  "source.css": path.join(__dirname, "vendor", "css.tmLanguage.json"),
};

async function makeRegistry() {
  const wasm = fs.readFileSync(path.join(path.dirname(req.resolve("vscode-oniguruma")), "onig.wasm")).buffer;
  await onig.loadWASM(wasm);
  return new vsctm.Registry({
    onigLib: Promise.resolve({
      createOnigScanner: (p) => new onig.OnigScanner(p),
      createOnigString: (s) => new onig.OnigString(s),
    }),
    loadGrammar: async (scope) => {
      const f = files[scope];
      if (!f) return null;
      return vsctm.parseRawGrammar(fs.readFileSync(f, "utf8"), f);
    },
  });
}

function collect(p, out) {
  const st = fs.statSync(p);
  if (st.isDirectory()) {
    for (const e of fs.readdirSync(p).sort()) {
      if (e === "node_modules" || e === ".git" || e === ".tmp") continue;
      collect(path.join(p, e), out);
    }
  } else if (st.isFile() && p.endsWith(".boink")) out.push(p);
}

async function main() {
  const args = process.argv.slice(2);
  const dump = args.includes("--dump");
  const targets = args.filter((a) => a !== "--dump");
  const list = [];
  for (const t of targets) collect(t, list);
  const grammar = await (await makeRegistry()).loadGrammar("text.html.boink");
  let bad = 0;
  for (const f of list) {
    const lines = fs.readFileSync(f, "utf8").split(/\r?\n/);
    if (lines.length > MAX_LINES) {
      console.log(`FAIL ${f}: ${lines.length} lines (limit ${MAX_LINES})`);
      bad++;
      continue;
    }
    let stack = vsctm.INITIAL;
    let timedOut = false;
    for (let i = 0; i < lines.length; i++) {
      const t0 = Date.now();
      const r = grammar.tokenizeLine(lines[i], stack, LINE_TIME_MS);
      if (r.stoppedEarly || Date.now() - t0 > LINE_TIME_MS) {
        console.log(`FAIL ${f}:${i + 1}: tokenizer time limit`);
        timedOut = true;
        break;
      }
      if (dump) {
        console.log(`${i + 1}: ${lines[i]}`);
        for (const tk of r.tokens) {
          console.log(`   [${tk.startIndex},${tk.endIndex}) ${JSON.stringify(lines[i].slice(tk.startIndex, tk.endIndex))} ${tk.scopes.slice(1).join(" ")}`);
        }
      }
      stack = r.ruleStack;
    }
    if (timedOut) { bad++; continue; }
    // A closed document leaves only the root rule on the stack.
    if (stack.depth > 1) {
      const probe = grammar.tokenizeLine("x", stack);
      const open = probe.tokens.length ? probe.tokens[0].scopes.slice(1).join(" ") : "?";
      console.log(`FAIL ${f}: ends with an open scope (depth ${stack.depth}): ${open}`);
      bad++;
    }
  }
  console.log(`${list.length - bad}/${list.length} files end with a closed scope stack`);
  process.exit(bad ? 1 : 0);
}
main().catch((e) => { console.error(e); process.exit(2); });
