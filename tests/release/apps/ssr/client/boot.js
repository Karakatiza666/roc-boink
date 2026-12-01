// The client of the server-rendered page: the flags are the path that the server rendered.
import { mount } from '/static/roc-boink-runtime.js';

window.serverText = document.getElementById('path').firstChild;
const flags = JSON.parse(document.getElementById('flags').textContent);
window.app = await mount({ wasm: '/static/app.wasm', root: document.getElementById('app'), flags, hydrate: true });
