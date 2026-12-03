// What can still reply to a test page's app, and a wait until nothing can (BOINK_CONSOLIDATE
// OD1, LW1). Test only: an init script of the test page (Playwright `addInitScript`:
// tests/spec/web.roc, scripts/boink-ops-diff.mjs), never in runtime.js or a release page.
//
// runtime.js starts its replies with setTimeout (timers, debounces, `Await` sleeps, the focus
// after an update), fetch (HTTP; the reply comes after the body, read with `arrayBuffer`),
// crypto.subtle.digest, setInterval (`every`) and requestAnimationFrame (`on_frame`), and its
// mount with fetch and WebAssembly.compile and instantiate; a task that waits on none of these
// (a join, a WebSocket) is in `app.tasks()`. A reply applies in the task or the microtasks
// where its source settles, so once all are 0 none is to come. An interval and a frame
// callback that asks for the next frame (`every`, `on_frame` on a page without the test clock)
// run as long as the app keeps them, so a page with one is never quiet: `wait` counts them
// but does not wait for them.
//
// The script runs before the page's own scripts, so the test clock (test-clock.js, on a page
// with `manual-time`) wraps these wrappers: its intervals, its frames and its timeouts above
// 0 ms wait for `testClock.advance` and never reach them, so they are not counted. Only a step
// moves that clock, so on such a page a task can wait on it, and `app.tasks()` is not counted
// there: the sources that reply by themselves (real timeouts, fetches, digests) are.
//
//   testQuiet.pending(opt)  the counts, by kind. Test only, for a runner whose driver arms a timer
//                        of its own in the page (SafariDriver, scripts/safari-spec.py): with
//                        `opt.driverDelay` (ms), one pending timer of that delay is left out
//                        (a second one of it still counts). Without `opt`, nothing is left out.
//   testQuiet.wait(ms)   resolves '' once all but intervals and frames are 0, else at ms of
//                        real time (at most) 'not quiet after N s: KIND COUNT, ...'
//   testQuiet.delays()  the delay in ms of each pending timer, for a diagnostic of a runner
//   testQuiet.pause(ms)  a real wait that is not counted, for the runner's own waits
(() => {
  if (window.testQuiet) return;
  const n = { timers: new Set(), intervals: new Set(), frames: new Set(), fetches: 0, digests: 0, wasm: 0 };
  const delays = new Map();
  const [st, ct, si, ci, raf, caf, fetch0, digest0] = [setTimeout, clearTimeout, setInterval, clearInterval, requestAnimationFrame, cancelAnimationFrame, fetch, SubtleCrypto.prototype.digest];
  window.setTimeout = (f, ms, ...a) => {
    const id = st((...b) => {
      n.timers.delete(id);
      delays.delete(id);
      if (typeof f === 'function') f(...b);
    }, ms, ...a);
    n.timers.add(id);
    delays.set(id, ms);
    return id;
  };
  window.clearTimeout = (id) => (n.timers.delete(id), delays.delete(id), ct(id));
  window.setInterval = (...a) => {
    const id = si(...a);
    n.intervals.add(id);
    return id;
  };
  window.clearInterval = (id) => (n.intervals.delete(id), ci(id));
  window.requestAnimationFrame = (f) => {
    const id = raf((t) => {
      n.frames.delete(id);
      f(t);
    });
    n.frames.add(id);
    return id;
  };
  window.cancelAnimationFrame = (id) => (n.frames.delete(id), caf(id));
  // A fetch counts until its body is read (any way), or until it fails.
  window.fetch = (...a) => {
    n.fetches++;
    return fetch0(...a).then(
      (r) => {
        let open = true;
        const done = () => open && ((open = false), n.fetches--);
        for (const m of ['arrayBuffer', 'text', 'json', 'blob', 'bytes', 'formData']) {
          const body = r[m];
          if (typeof body === 'function') r[m] = () => body.call(r).finally(done);
        }
        return r;
      },
      (e) => {
        n.fetches--;
        throw e;
      },
    );
  };
  SubtleCrypto.prototype.digest = function (...a) {
    n.digests++;
    return digest0.apply(this, a).finally(() => n.digests--);
  };
  for (const m of ['compile', 'instantiate', 'compileStreaming', 'instantiateStreaming']) {
    const f = WebAssembly[m];
    if (typeof f !== 'function') continue;
    WebAssembly[m] = (...a) => {
      n.wasm++;
      return f.apply(WebAssembly, a).finally(() => n.wasm--);
    };
  }
  const pending = (opt) => ({
    timers: n.timers.size - (opt?.driverDelay !== undefined && [...delays.values()].includes(opt.driverDelay) ? 1 : 0),
    intervals: n.intervals.size,
    frames: n.frames.size,
    fetches: n.fetches,
    digests: n.digests,
    wasm: n.wasm,
    tasks: !window.testClock && typeof window.app?.tasks === 'function' ? window.app.tasks() : 0,
  });
  const pause = (ms) => new Promise((ok) => st(ok, ms));
  window.testQuiet = {
    pending,
    pause,
    delays: () => [...delays.values()],
    async wait(ms) {
      const t0 = performance.now();
      for (;;) {
        const left = Object.entries(pending()).filter(([k, v]) => v > 0 && k !== 'intervals' && k !== 'frames');
        if (left.length === 0) return '';
        if (performance.now() - t0 >= ms) return `not quiet after ${ms / 1000} s: ${left.map(([k, v]) => `${k} ${v}`).join(', ')}`;
        await pause(5);
      }
    },
  };
})();
