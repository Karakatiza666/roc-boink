// The test hook of the SSR example's check flavor (scripts/ssr.sh build check copies it to
// dist/_boink/check-hook.js and adds its script tag before the boot's; it never reaches the
// release flavor's dist/). The boot that `boink build --check` writes (`check: true`, flags from
// the flags element, `hydrate: true`) runs after this module, so the hook sees the server's
// nodes before the runtime starts: window.serverNodes and window.serverText, so a test can see
// that hydration kept them (as examples/hydrate_l3/www/index.html). check-repairs.js is the
// console lines of hydration's repairs (M7).
import './check-repairs.js';

const root = document.getElementById('app');
window.serverNodes = [...root.querySelectorAll('*')];
window.serverText = root.querySelector('#hello')?.firstChild ?? null;
