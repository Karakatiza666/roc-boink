// Boot of the SSR example, release flavor (scripts/ssr.sh build release copies it to
// build/ssr/release/www/boot.js). A file, not an inline script, so the page runs under
// the server's CSP `script-src 'self' 'wasm-unsafe-eval'`. The flags are the server's
// string, carried as a JSON string literal in the flags element; the runtime adopts the
// server's nodes in #app (hydrate: true).
import { mount } from './runtime.js';

const flags = JSON.parse(document.getElementById('boink-flags').textContent);
window.app = await mount({ wasm: '/static/app.wasm', root: document.getElementById('app'), flags, hydrate: true });
