// Dev mode level 3 on the web platform (docs/DEV-MODEL-KEEP.md, step D4a): the TodoMVC
// model through roc_keep_save and roc_keep_load, by the check host's exports `keep_save`,
// `keep_put` and `keep_status` (platforms/web/host/host.zig). No DOM: `start`
// runs `init!` and the mount into the op list, as scripts/prerender.mjs does.
// Usage: node tests/keep/keep_test.mjs <dir> (tests/keep/run.sh builds the apps).
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';

const dir = process.argv[2];

async function app(name) {
  const { instance } = await WebAssembly.instantiate(await readFile(`${dir}/${name}.wasm`), { env: { js_wait: () => 0 } });
  const x = instance.exports;
  const put = (s) => {
    const b = new TextEncoder().encode(s);
    const p = x.js_alloc(b.length);
    new Uint8Array(x.memory.buffer).set(b, p);
    return [p, b.length];
  };
  // [code, len, bytes] (keep_save, keep_status).
  const buf = (p) => {
    const [code, len] = new Uint32Array(x.memory.buffer, p, 2);
    return { code, text: new TextDecoder().decode(new Uint8Array(x.memory.buffer, p + 8, len)) };
  };
  return {
    x,
    start: (flags) => x.start(...put(flags)),
    keepPut: (s) => x.keep_put(...put(s)),
    save: () => buf(x.keep_save()),
    status: () => buf(x.keep_status()),
    render: () => {
      const p = x.render_static();
      const len = new Uint32Array(x.memory.buffer, p, 1)[0];
      return new TextDecoder().decode(new Uint8Array(x.memory.buffer, p + 4, len));
    },
  };
}

let fails = 0;
async function check(what, f) {
  try {
    await f();
    console.log(`keep: ok   ${what}`);
  } catch (e) {
    fails++;
    console.log(`keep: FAIL ${what}: ${e.message}`);
  }
}

for (const name of ['todomvc-keep', 'todomvc_tpl-keep']) {
  let fresh;
  await check(`${name}: a fresh start saves the model of init!`, async () => {
    const a = await app(name);
    a.start('2');
    assert.deepEqual(a.status(), { code: 0, text: '' });
    const s = a.save();
    assert.equal(s.code, 1, s.text);
    fresh = JSON.parse(s.text);
    assert.equal(fresh.todos.length, 2);
    assert.equal(fresh.filter, 'all');
  });
  await check(`${name}: init! runs, then keep.load gives the model the view mounts with`, async () => {
    const kept = {
      ...fresh,
      todos: [...fresh.todos.map((t) => ({ ...t, done: true })), { id: 't7', title: 'bread', done: false, editing: false, draft: '' }],
      draft: 'milk',
      filter: 'active',
      next_id: 8,
    };
    const b = await app(name);
    b.keepPut(JSON.stringify(kept));
    b.start('2');
    assert.deepEqual(b.status(), { code: 1, text: '' });
    const s = b.save();
    assert.equal(s.code, 1, s.text);
    assert.deepEqual(JSON.parse(s.text), kept);
    const html = b.render();
    assert.match(html, /bread/);
    // The filter is "active": the done todos of init! are not shown.
    assert.doesNotMatch(html, /todo 0/);
  });
  await check(`${name}: a text it cannot read is not kept, and the model of init! stays`, async () => {
    const c = await app(name);
    c.keepPut('{"todos":5}');
    c.start('2');
    const st = c.status();
    assert.equal(st.code, 2);
    assert.ok(st.text.length > 0);
    assert.deepEqual(JSON.parse(c.save().text), fresh);
    assert.match(c.render(), /todo 1/);
  });
}

// todomvc-keep-plain: the copy with `keep`, built with no flavor word (S7: plain builds ignore `keep`).
for (const name of ['todomvc', 'todomvc-keep-plain']) {
  await check(`${name} (plain check flavor): "no keep" both ways`, async () => {
    const a = await app(name);
    a.keepPut('{}');
    a.start('2');
    assert.deepEqual(a.status(), { code: 2, text: 'no keep' });
    assert.deepEqual(a.save(), { code: 0, text: 'no keep' });
    assert.match(a.render(), /todo 1/);
  });
}

for (const name of ['todomvc-keep-release', 'todomvc_tpl-keep-release']) {
  await check(`${name}: no keep exports, and it starts`, async () => {
    const r = await app(name);
    for (const e of ['keep_save', 'keep_put', 'keep_status']) assert.equal(r.x[e], undefined, e);
    r.start('2');
    assert.ok(r.x.cmd_len() > 0);
  });
}

if (fails) {
  console.log(`keep: ${fails} failed`);
  process.exit(1);
}
