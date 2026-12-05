// A browser without JSPI, for the web specs of RD1a (docs/BOINK_SIGNALS.md 5.3). Test-only: no
// release page loads it, and runtime.js has no code for it (0 B; scripts/hold-check.sh). serve.mjs
// puts it in the page, before any other script, only when the page URL has `nojspi`, so runtime.js
// reads no `WebAssembly.Suspending` or `WebAssembly.promising` when it is evaluated.
delete WebAssembly.Suspending;
delete WebAssembly.promising;
window.testNoJspi = true;
