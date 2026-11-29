// Boot of the served SPA example (scripts/spa.sh build copies it to build/spa/release/www/).
// A file, not an inline script, so the page runs under the server's CSP
// `script-src 'self' 'wasm-unsafe-eval'`. Absolute URLs: the same index.html answers every
// deep link (/a/b), where a relative URL would name a file under /a/. The flags are the path
// the browser opened; `check: false`, as app.wasm is the release flavor.
import { mount } from '/runtime.js';

window.app = await mount({ wasm: '/app.wasm', root: document.getElementById('app'), flags: location.pathname, check: false });
