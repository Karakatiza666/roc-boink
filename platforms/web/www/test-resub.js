// The `resub` hook of the web spec runner (docs/BOINK_SPECS.md 6.7, row SP4a; before, a step
// of tests/e2e/parity.mjs). Test-only: no release page loads it. serve.mjs puts it in the
// page, before runtime.js, only when the page URL has `resub` (tests/spec/web.roc adds it for
// a spec with the web host line `(host resub)`).
//
// `testResub.run(app)` replays, in one update, an UNSUB and a SUB of the colour scheme
// subscription's id twice. The engine never gives an id again (a handle has a generation), so
// only this reaches the `mounted` check of runtime.js for an entry replaced under the same
// id (tests/parity/specs/media_renew.scm). The exports the runtime gets are a copy, so `run`
// can give it an op list of its own; the copy keeps the last fire of the scheme subscription
// as [block low word, block high word, index].
(() => {
  const inst = WebAssembly.instantiate;
  WebAssembly.instantiate = async (...a) => {
    const r = await inst.apply(WebAssembly, a);
    if (!(r instanceof WebAssembly.Instance)) return r;
    const real = r.exports, x = { ...real }, R = { fire: null, ops: null };
    const dec = new TextDecoder('utf-8', { ignoreBOM: true });
    x.fire = (lo, hi, i, p, l) => {
      const data = dec.decode(new Uint8Array(real.memory.buffer, p, l));
      if (data === 'light' || data === 'dark') R.fire = [lo, hi, i];
      return real.fire(lo, hi, i, p, l);
    };
    x.cmd_ptr = () => (R.ops ? R.ops[0] : real.cmd_ptr());
    x.cmd_len = () => { if (!R.ops) return real.cmd_len(); const n = R.ops[1]; R.ops = null; return n; };
    window.testResub = {
      run: (app) => {
        const f = R.fire;
        if (!f) return 'no scheme fire';
        const arg = new TextEncoder().encode('prefers-color-scheme\ndark\nlight');
        const ptr = real.memory.grow(1) * 65536, k = ptr + 4096;
        new Uint8Array(real.memory.buffer, k, 5).set(new TextEncoder().encode('media'));
        const padded = new Uint8Array(Math.ceil(arg.length / 4) * 4);
        padded.set(arg);
        // SUB block (two words), index, kind (a string at k), arg (inline: its length, then its words).
        const sub = [10, f[0], f[1], f[2], 0, k, 5, arg.length, ...new Uint32Array(padded.buffer)];
        const w = [11, f[0], f[1], f[2], ...sub, 11, f[0], f[1], f[2], ...sub];
        new Uint32Array(real.memory.buffer, ptr, w.length).set(w);
        app.devApply(() => { R.ops = [ptr, w.length]; return true; });
        return 'ok';
      },
    };
    return { exports: x };
  };
})();
