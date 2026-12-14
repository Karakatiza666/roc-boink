// Boot of the SSR example, check flavor (scripts/ssr.sh build check copies it to
// build/ssr/check/www/boot.js; it never reaches a release www/). As boot.js, plus the
// test hook: the server's nodes before the runtime starts (window.serverNodes,
// window.serverText), so a test can see that hydration kept them (as
// examples/hydrate/www/index.html), `check: true` (the render law and the checks), and
// check-repairs.js, the console lines of hydration's repairs (M7).
import './check-repairs.js';
import { mount } from './runtime.js';

const root = document.getElementById('app');
window.serverNodes = [...root.querySelectorAll('*')];
window.serverText = root.querySelector('#hello')?.firstChild ?? null;
const flags = JSON.parse(document.getElementById('boink-flags').textContent);
window.app = await mount({ wasm: '/static/app.wasm', root, flags, check: true, hydrate: true, addons: { router: () => import('/static/router.js') } });
