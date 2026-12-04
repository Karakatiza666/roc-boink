// The boot hold of the web spec runner (docs/BOINK_SPECS.md 6.18, row JF3). Test-only: no release
// page loads it, and runtime.js has no code for it (0 B; scripts/hold-check.sh). serve.mjs puts it
// in the page, before any other script, only when the page URL has `hold`.
//
// The hold: `WebAssembly.compile` waits for `window.boinkHold`, a promise, so runtime.js's `mount`
// waits there, after the page loaded and before it reads the server's nodes. The spec's steps act
// on the page meanwhile (a fill, a check, a page script). `testHold.release()` (the runner's
// `release-boot`) ends the wait. `testHold.lines` keeps the console lines of the page (the check
// host's repair lines of hydration, M7; `expect-repairs`, `expect-log`).
(() => {
  let release;
  const hold = new Promise((done) => (release = done));
  const lines = [];
  for (const k of ['log', 'warn', 'error']) {
    const f = console[k];
    console[k] = (...a) => (lines.push(a.map(String).join(' ')), f.apply(console, a));
  }
  const compile = WebAssembly.compile;
  WebAssembly.compile = (...a) => hold.then(() => compile.apply(WebAssembly, a));
  window.boinkHold = hold;
  window.testHold = {
    held: true,
    lines,
    release() {
      this.held = false;
      release();
      return 'ok';
    },
  };
})();
