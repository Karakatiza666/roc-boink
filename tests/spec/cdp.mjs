// The web runner's `ime` step (JF1; docs/BOINK_SPECS.md): a real composition in the page's
// focused field through Chromium's DevTools protocol, which roc-playwright 0.15.1 has no call
// for. The runner starts Chromium with `--remote-debugging-port=PORT` (SPEC_CDP_PORT) and runs
//
//   node tests/spec/cdp.mjs PORT URL preedit TEXT CURSOR|end | commit TEXT | clear-commit TEXT
//
// for the page whose URL starts with URL. `preedit` is `Input.imeSetComposition` (CURSOR: the
// caret in the preedit in UTF-8 bytes, as the Blitz harness's `ime preedit`; an empty TEXT
// cancels the composition), `commit` is `Input.insertText` (it commits a composition), and
// `clear-commit` sends an empty preedit and the commit together, as the input methods of Linux
// do (behavior I5). It prints `ok`, or why it failed (exit 1); 5 s at most.
const [port, url, op, text = '', cursor = 'end'] = process.argv.slice(2);
const fail = (why) => {
  process.stdout.write(why + '\n');
  process.exit(1);
};
setTimeout(() => fail('cdp: no answer in 5 s'), 5000).unref();
const utf16 = (s, bytes) => (bytes === 'end' ? s.length : Buffer.from(s).subarray(0, Number(bytes)).toString().length);
let commands;
if (op === 'preedit') {
  const at = utf16(text, cursor);
  commands = [['Input.imeSetComposition', { text, selectionStart: at, selectionEnd: at }]];
} else if (op === 'commit') {
  commands = [['Input.insertText', { text }]];
} else if (op === 'clear-commit') {
  commands = [['Input.imeSetComposition', { text: '', selectionStart: 0, selectionEnd: 0 }], ['Input.insertText', { text }]];
} else {
  fail(`cdp: no op ${JSON.stringify(op)} (preedit, commit or clear-commit)`);
}
const targets = await fetch(`http://127.0.0.1:${port}/json/list`).then((r) => r.json(), (e) => fail(`cdp: no DevTools endpoint on port ${port}: ${e.message}`));
const page = targets.find((t) => t.type === 'page' && t.url.startsWith(url));
if (!page) fail(`cdp: no page at ${url} (${targets.map((t) => t.url).join(', ')})`);
const ws = new WebSocket(page.webSocketDebuggerUrl);
await new Promise((done, no) => {
  ws.onopen = done;
  ws.onerror = () => no(fail('cdp: the page socket did not open'));
});
const waiting = new Map();
ws.onmessage = (m) => {
  const r = JSON.parse(m.data);
  const w = waiting.get(r.id);
  if (w) (waiting.delete(r.id), w(r));
};
// All commands are sent before the first answer is read: one burst, as one pass of an input
// method's events.
const answers = commands.map(([method, params], i) => {
  const id = i + 1;
  const answer = new Promise((done) => waiting.set(id, done));
  ws.send(JSON.stringify({ id, method, params }));
  return answer;
});
for (const r of await Promise.all(answers)) if (r.error) fail(`cdp: ${r.error.message}`);
ws.close();
process.stdout.write('ok\n');
process.exit(0);
