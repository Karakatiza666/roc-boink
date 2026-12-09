// The `template` hook of the web spec runner (row TR1). Test-only: no release page loads it.
// serve.mjs puts it in the page, before runtime.js, only when the page URL has `template`
// (tests/spec/web.roc adds it for a spec with the web host line `(host template ...)`).
//
// `testTemplate.run(app, html, refs)` gives runtime.js, in one update, a TEMPLATE op with the
// markup `html` and the ref paths `refs` ("0.1 0.2.0"), a CLONE of it at the end of `#app`, and
// a TEXT op `@R` for each ref R. So any markup goes through runtime.js `build` and the ref walk,
// also markup the engine never prints. It gives a dump of the cloned nodes (an element as
// `<tag a="v">kids</tag>`, `svg:` or `math:` before a foreign tag, a template's content in
// `[...]`; a text as "t"; a comment as <!--c-->), or `error: MESSAGE` when the update throws.
// `testTemplate.static(html)` makes `render_static` give `html` from then on (spec `static_inert`): the
// law then reads a static render that the app cannot make, `<img src=x onerror=...>`, and
// `testTemplate.ran()` says whether a handler of it ran (`window.__ran`).
// A run makes at most 1000 elements: a reader that starts again at the start of the markup
// throws then, and does not loop.
const BAD = 'data:image/png;base64,AA==';
(() => {
  const inst = WebAssembly.instantiate;
  const R = { ops: null };
  WebAssembly.instantiate = async (...a) => {
    const r = await inst.apply(WebAssembly, a);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const real = r.exports, x = { ...real };
    x.render_static = () => R.static ?? real.render_static();
    x.cmd_ptr = () => (R.ops ? R.ops[0] : real.cmd_ptr());
    x.cmd_len = () => { if (!R.ops) return real.cmd_len(); const n = R.ops[1]; R.ops = null; return n; };
    let next = 1 << 20;
    window.testTemplate = {
      static: (html) => {
        const b = new TextEncoder().encode(html);
        const ptr = real.memory.grow(Math.ceil((b.length + 4) / 65536)) * 65536;
        new Uint32Array(real.memory.buffer, ptr, 1)[0] = b.length;
        new Uint8Array(real.memory.buffer, ptr + 4, b.length).set(b);
        R.static = ptr;
        return 'ok';
      },
      // After a probe image with the same broken source has given its error: a handler of the render's `img` has run by then.
      ran: () => new Promise((done) => {
        const i = new window.Image();
        i.onerror = () => setTimeout(() => done(String(window.__ran)), 0);
        i.src = BAD;
      }),
      run: (app, html, refs) => {
        const root = document.getElementById('app');
        const id = next++, base = (next++) << 4;
        const enc = new TextEncoder();
        const words = (s) => {
          const b = enc.encode(s), p = new Uint8Array(Math.ceil(b.length / 4) * 4);
          p.set(b);
          return [b.length, ...new Uint32Array(p.buffer)];
        };
        const paths = refs === '' ? [] : refs.split(' ').map((p) => p.split('.').map(Number));
        const bytes = enc.encode(html);
        const ptr = real.memory.grow(Math.ceil((bytes.length + 65536) / 65536)) * 65536, k = ptr + 32768;
        new Uint8Array(real.memory.buffer, k, bytes.length).set(bytes);
        const w = [1, id, k, bytes.length, paths.length, ...paths.flatMap((p) => [p.length, ...p]), 2, id, base, 0xffffffff];
        paths.forEach((_, r) => w.push(3, base + r, ...words(`@${r}`)));
        new Uint32Array(real.memory.buffer, ptr, w.length).set(w);
        const before = root.childNodes.length;
        const made = [document.createElement, document.createElementNS];
        let left = 1000;
        const capped = (f) => function (...v) {
          if (--left < 0) throw new Error('the run made 1000 elements (the step limit of the hook)');
          return f.apply(this, v);
        };
        document.createElement = capped(made[0]);
        document.createElementNS = capped(made[1]);
        try {
          app.devApply(() => { R.ops = [ptr, w.length]; return true; });
        } catch (e) {
          return `error: ${e.message}`;
        } finally {
          [document.createElement, document.createElementNS] = made;
          R.ops = null;
        }
        const added = [...root.childNodes].slice(before);
        for (const n of added) n.remove();
        return added.map(dump).join('');
      },
    };
    return { exports: x };
  };
  const NS = { 'http://www.w3.org/2000/svg': 'svg:', 'http://www.w3.org/1998/Math/MathML': 'math:' };
  function dump(n) {
    if (n.nodeType === 3) return JSON.stringify(n.data);
    if (n.nodeType === 8) return `<!--${n.data}-->`;
    const tag = (NS[n.namespaceURI] ?? '') + n.localName;
    const attrs = [...n.attributes].map((a) => ` ${a.name}=${JSON.stringify(a.value)}`).join('');
    const kids = [...n.childNodes].map(dump).join('');
    const content = n instanceof HTMLTemplateElement ? `[${[...n.content.childNodes].map(dump).join('')}]` : '';
    return `<${tag}${attrs}>${content}${kids}</${tag}>`;
  }
})();
