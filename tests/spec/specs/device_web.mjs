// devices.js in a real browser with a fake `navigator.getGamepads`, on tests/spec/specs/device_app.roc:
// the words of the input block against the shared vector tests/unit/input_block.txt, the releases on
// a lost focus, the gamepad slots, rumble, menu focus, the facts and the key labels.
//   scripts/roc-build-app.sh <roc> size tests/spec/specs/device_app.roc <app.wasm>
//   PW=<playwright>/index.mjs node tests/spec/specs/device_web.mjs platforms/web/www <app.wasm>
// Exit 1 on a failed check.
import http from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [dir, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}
const hex = (w) => '0x' + (w >>> 0).toString(16).padStart(8, '0');
const eq = (got, want, what) => check(got === want, got === want ? what : `${what}: ${JSON.stringify(got)}, not ${JSON.stringify(want)}`);

// The words of the shared vector, by their index in `fixed`.
const vector = new Map();
for (const line of readFileSync(new URL('../../unit/input_block.txt', import.meta.url), 'utf8').split('\n')) {
  const [kind, index, value] = line.split('\t');
  if (kind === 'word') vector.set(Number(index), Number(value));
}

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  const file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  try {
    res.writeHead(200, { 'content-type': { '.html': 'text/html', '.js': 'text/javascript', '.wasm': 'application/wasm' }[path.extname(file || '')] ?? 'text/html', 'cache-control': 'no-store' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;
const browser = await chromium.launch({ env: browserEnv() });
const errors = [];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function open(init) {
  const context = await browser.newContext({ viewport: { width: 1000, height: 640 }, deviceScaleFactor: 2 });
  const page = await context.newPage();
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && !/favicon|404/.test(m.text()) && errors.push(m.text()));
  await page.addInitScript(init ?? (() => {}));
  await page.addInitScript(() => {
    // The blocks that game.js writes into the wasm memory: word 0 is the version 1, word 1 the
    // number of words.
    window.blocks = [];
    const set = Uint32Array.prototype.set;
    Uint32Array.prototype.set = function (from, at) {
      if (from.length === 200 && from[0] === 1 && from[1] === 200 && this.length === 200) window.blocks.push([...from]);
      return set.call(this, from, at);
    };
    // Gamepads by index, and what their motors were told.
    window.pads = [];
    window.rumbles = [];
    navigator.getGamepads = () => window.pads;
    navigator.vibrate = (ms) => (window.rumbles.push(['phone', ms]), true);
    window.fakePad = (index, id, { mapping = 'standard', rumble = true } = {}) => ({
      index, id, mapping, connected: true, timestamp: 0,
      axes: [0, 0, 0, 0],
      buttons: Array.from({ length: 17 }, () => ({ pressed: false, value: 0 })),
      vibrationActuator: rumble ? {
        playEffect: (type, o) => (window.rumbles.push([index, type, o.strongMagnitude, o.weakMagnitude, o.duration]), Promise.resolve()),
        reset: () => (window.rumbles.push([index, 'reset']), Promise.reject(new Error('refused'))),
      } : null,
    });
    window.hold = (index, button, value = 1) => (window.pads[index].buttons[button] = { pressed: value > 0.5, value });
    window.post = (records) => {
      const words = new Uint32Array([1, ...records.flat()]);
      document.getElementById('app')[Symbol.for('boink.services')].ports.get(0x80000002).post(new Uint8Array(words.buffer));
    };
    window.pointer = (type, target, init) => (typeof target === 'string' ? document.querySelector(target) : target).dispatchEvent(new PointerEvent(type, { bubbles: true, composed: true, cancelable: true, ...init }));
    window.key = (type, code, key = '') => document.body.dispatchEvent(new KeyboardEvent(type, { code, key, bubbles: true }));
  });
  await page.goto(url);
  await page.waitForSelector('#show');
  await sleep(400);
  // Run `act` in one task, and give the block of the next vsync turn.
  page.turn = async (act, arg) => {
    await page.evaluate(([source, a]) => {
      (0, eval)(`(${source})`)(a);
      window.blocks.length = 0;
    }, [String(act ?? (() => {})), arg]);
    await page.waitForFunction(() => window.blocks.length > 0);
    return page.evaluate(() => window.blocks[0]);
  };
  page.show = async () => {
    await sleep(80);
    await page.evaluate(() => document.getElementById('show').click());
    return page.textContent('#pads');
  };
  return page;
}

// A browser with no Keyboard Map, so that the labels are learned and counted.
const page = await open(() => Object.defineProperty(navigator, 'keyboard', { value: undefined }));

// ---- the shared vector ----

const PS = 'DualSense (STANDARD GAMEPAD Vendor: 054c Product: 0ce6)';
const NINTENDO = '057e-2009-Pro Controller';
await page.turn(([ps, nintendo]) => {
  window.pads = [fakePad(0, ps), fakePad(1, 'other'), fakePad(2, nintendo, { rumble: false })];
}, [PS, NINTENDO]);
// The frame before: what is held, so that the measured frame has no press edge of it.
await page.turn(() => {
  hold(0, 1);
  hold(0, 7);
  hold(2, 3);
  key('keydown', 'KeyW', 'w');
  for (const [code, k] of [['KeyA', 'a'], ['KeyS', 's'], ['KeyD', 'd']]) key('keydown', code, k), key('keyup', code, k);
  pointer('pointermove', 'canvas', { isPrimary: true, pointerType: 'mouse', clientX: 257.25, clientY: 222.125 });
  pointer('pointerdown', 'canvas', { isPrimary: true, pointerType: 'mouse', clientX: 257.25, clientY: 222.125, buttons: 3 });
  pointer('pointerdown', '#other', { pointerId: 21, pointerType: 'pen', buttons: 1 });
  pointer('pointerdown', 'canvas', { pointerId: 7, pointerType: 'touch', clientX: 600, clientY: 120, buttons: 1 });
  pointer('pointermove', 'canvas', { pointerId: 7, pointerType: 'touch', clientX: 554, clientY: 123, buttons: 1 });
});
await sleep(100);
const w = await page.turn(() => {
  hold(0, 1, 0);
  hold(0, 0);
  window.pads[0].axes = [1, -1, 0, 0.25];
  hold(2, 3, 0);
  key('keydown', 'F13', 'F13');
  key('keydown', 'KeyE', 'e');
  key('keyup', 'KeyE', 'e');
  const mouse = { isPrimary: true, pointerType: 'mouse', clientX: 260.25, clientY: 220.125 };
  pointer('pointermove', 'canvas', { ...mouse, buttons: 1 });
  pointer('pointermove', 'canvas', { ...mouse, buttons: 17 });
  const canvas = document.querySelector('canvas');
  const wheel = (o) => canvas.dispatchEvent(new WheelEvent('wheel', { bubbles: true, cancelable: true, ...o }));
  wheel({ deltaX: 1.5, deltaY: -100 });
  wheel({ deltaY: -50 * Math.LN2, ctrlKey: true });
  pointer('pointerup', '#other', { pointerId: 21, pointerType: 'pen' });
  pointer('pointerdown', '#virtual', { pointerId: 22, pointerType: 'pen', buttons: 1 });
  pointer('pointermove', 'canvas', { pointerId: 7, pointerType: 'touch', clientX: 550, clientY: 125 });
  pointer('pointercancel', 'canvas', { pointerId: 7, pointerType: 'touch' });
  pointer('pointerdown', 'canvas', { pointerId: 0, pointerType: 'touch', clientX: 150, clientY: 200 });
  pointer('pointerdown', 'canvas', { pointerId: 300, pointerType: 'touch', clientX: 131.75, clientY: 116.5 });
  pointer('pointerup', 'canvas', { pointerId: 300, pointerType: 'touch', clientX: 132.25, clientY: 116 });
});

const same = (indices, what) => {
  const wrong = indices.filter((i) => w[i] !== (vector.get(i) ?? 0));
  check(wrong.length === 0, `vector: ${what}${wrong.map((i) => `; word ${i} is ${hex(w[i])}, not ${hex(vector.get(i) ?? 0)}`).join('')}`);
};
const range = (first, count) => Array.from({ length: count }, (_, i) => first + i);
same([0, 1, 10, 11, 12], 'the header and the surface');
same(range(14, 16), 'keys down and pressed');
same(range(30, 6), 'pointer, motion, mouse buttons');
eq(w[36], vector.get(36) & ~1, 'vector: focused and the label count (no pointer lock here)');
same(range(37, 5), 'keys and buttons released');
same(range(42, 3), 'wheel and zoom');
eq(hex(w[45]), hex(0xffff0000), 'one notch up for 100 px');
same(range(46, 6), 'surface, scale, virtual buttons');
eq(hex(w[54]), hex((vector.get(54) & 0xffff) | 0x10000), 'vector: gamepad 0 info, first generation');
same(range(55, 7), 'gamepad 0 buttons, sticks, triggers');
same([...range(71, 7)], 'gamepad 2 buttons');
eq(hex(w[70]), hex(vector.get(70)), 'vector: gamepad 2 info');
// The slot of a touch is the first free one: compare each touch with the slot of the vector.
const slot = (id) => range(0, 10).map((i) => w.slice(86 + 8 * i, 94 + 8 * i)).find((t) => t[0] && t[0] >>> 8 === id);
for (const [id, at] of [[0, 86], [300, 118], [7, 158]]) {
  const t = slot(id) ?? [];
  const wrong = range(0, 7).filter((i) => t[i] !== (vector.get(at + i) ?? 0));
  check(t.length > 0 && wrong.length === 0, `vector: touch ${id}${wrong.map((i) => `; word ${i} is ${hex(t[i] ?? 0)}, not ${hex(vector.get(at + i) ?? 0)}`).join('')}`);
  check(t[7] < 2000, `touch ${id} has an age in ms (${t[7]})`);
}
const changes = range(167, w[166]).map((i) => w[i]);
const codes = changes.map((c) => `${c & 1023}${c & 1024 ? 'd' : 'u'}${(c >>> 11) & 3}`);
for (const i of range(167, 5)) {
  const c = vector.get(i);
  const code = `${c & 1023}${c & 1024 ? 'd' : 'u'}${(c >>> 11) & 3}`;
  check(codes.includes(code), `vector: the change ${code} is in the list (${codes.join(' ')})`);
}
check(changes.every((c) => c >>> 13 < 2000), 'each change is less than 200 ms old');
const ages = changes.map((c) => c >>> 13);
check(ages.every((a, i) => i === 0 || a <= ages[i - 1]), `the oldest change is first (${ages.join(' ')})`);
eq(await page.show(), 'yes playstation 1 yes; yes other 1 yes; focused yes [0 300 ]', 'core decodes the pads and the touches');

const next = await page.turn();
check([22, 25, 32, 33, 35, 37, 41, 42, 43, 44, 45, 50, 51, 56, 57, 72, 73].every((i) => next[i] === 0), 'the edges and the motion are of one vsync turn');
eq(next.slice(86, 166).filter((_, i) => i % 8 === 0).filter((t) => t).map((t) => `${t >>> 8}:${t & 255}`).join(' '), '0:1', 'an ended and a canceled touch are gone after their turn');

// ---- a lost focus ----

const lost = await page.turn(() => window.dispatchEvent(new Event('blur')));
check(range(14, 8).concat(range(22, 8)).every((i) => lost[i] === 0) && lost[34] === 0, 'a lost focus: no key and no button is down');
check((lost[37] & (1 << 22)) !== 0 && (lost[40] & (1 << 3)) !== 0, 'a lost focus: KeyW and F13 are released');
eq(lost[41], 1 | 16, 'a lost focus: the mouse buttons are released');
check(lost[49] === 0 && lost[51] === 1 << 3, 'a lost focus: the virtual button is released');
check([55, 58, 59, 60].every((i) => lost[i] === 0) && lost[57] === vector.get(55), `a lost focus: the gamepad is released (${hex(lost[57])})`);
eq(range(0, 10).map((i) => lost[86 + 8 * i]).filter((t) => t).map((t) => t & 255).join(), '9', 'a lost focus cancels the touches');
eq(lost[36] & 2, 0, 'focused is off');
const still = await page.turn(() => hold(0, 3));
check(still[55] === 0 && still[56] === 0, 'with no focus a gamepad gives nothing');
const back = await page.turn(() => window.dispatchEvent(new Event('focus')));
check(back[55] === (vector.get(55) | 8) >>> 0 && back[56] === 0, `what is held when the focus comes back is down with no press (${hex(back[55])} ${hex(back[56])})`);

// ---- the two lists of key codes ----

// controls.js gives the keys down, devices.js the releases: each key has the same bit in both.
const codes_ = await page.evaluate(() => {
  const letters = [...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'].map((c) => 'Key' + c);
  const series = (prefix, first, count) => Array.from({ length: count }, (_, i) => prefix + (first + i));
  return [...letters, ...series('Digit', 0, 10), ...series('Numpad', 0, 10), ...series('F', 1, 24), ...'Space Enter Escape Tab Backspace ArrowUp ArrowDown ArrowLeft ArrowRight ShiftLeft ShiftRight ControlLeft ControlRight AltLeft AltRight MetaLeft MetaRight Minus Equal BracketLeft BracketRight Backslash Semicolon Quote Backquote Comma Period Slash CapsLock Insert Delete Home End PageUp PageDown NumpadAdd NumpadSubtract NumpadMultiply NumpadDivide NumpadDecimal NumpadEnter IntlBackslash IntlRo IntlYen ContextMenu NumLock'.split(' ')];
});
await page.turn((all) => all.forEach((c) => key('keydown', c)), codes_);
const held = await page.turn();
const up = await page.turn((all) => all.forEach((c) => key('keyup', c)), codes_);
const keyWords = (b, at) => b.slice(at, at + 4).map(hex).join(' ');
eq(keyWords(held, 14), '0xffffffff 0xffffffff 0xffffffff 0x000fffff', 'all 116 keys are down');
eq(keyWords(up, 37), keyWords(held, 14), 'each key that is down is released by the same bit');

// ---- gamepad slots, the analog limits, another mapping ----

// A new page: its slots are free.
const slotsPage = await open();
await slotsPage.turn(() => {
  window.pads = [fakePad(0, 'a'), fakePad(1, 'b')];
});
let p = await slotsPage.turn(() => hold(0, 6, 0.5));
check((p[55] & 64) !== 0 && p[60] === 32768, `L2 is down at 0.5 (${hex(p[55])} ${hex(p[60])})`);
p = await slotsPage.turn(() => hold(0, 6, 0.45));
check((p[55] & 64) !== 0, 'L2 stays down above 0.4');
p = await slotsPage.turn(() => hold(0, 6, 0.39));
check((p[55] & 64) === 0 && (p[57] & 64) !== 0, 'L2 is up below 0.4');
const before = p[54];
p = await slotsPage.turn(() => {
  hold(0, 0);
});
p = await slotsPage.turn(() => (window.pads = [null, window.pads[1]]));
check(p[54] === 0 && p[55] === 0 && p[57] === 1, `a gamepad that goes releases its buttons (${hex(p[54])} ${hex(p[57])})`);
p = await slotsPage.turn(() => (window.pads = [fakePad(3, 'a'), window.pads[1]]));
eq(hex(p[54]), hex(before), 'the same gamepad gets its slot and its generation back');
await slotsPage.turn(() => (window.pads = [null, window.pads[1]]));
p = await slotsPage.turn(() => {
  const raw = fakePad(4, 'Vendor: 045e', { mapping: '' });
  raw.buttons[12] = { pressed: true, value: 1 };
  raw.axes = [0, 1];
  window.pads = [raw, window.pads[1], fakePad(5, 'c'), fakePad(6, 'd'), fakePad(7, 'e')];
});
// Slots 0 and 2 last held a Vendor gamepad or another one; slot 3 was never used.
const slots = range(0, 4).map((i) => p.slice(54 + 8 * i, 62 + 8 * i));
const raw = slots.find((s) => s[1] === 1 << 12);
check(!!raw && ((raw[0] >>> 1) & 7) === 4 && raw[4] === 0x7fff0000 && raw[6] === 0, 'another mapping: raw buttons and axes, family Other');
check(slots.every((s) => s[0] & 1), 'four gamepads fill the slots, a fifth is left out');
check(slots.filter((s) => s[0] >>> 16 > 1).length > 0, 'a slot that another gamepad takes has a new generation');

// ---- rumble ----

const motors = await open();
await motors.turn(() => {
  window.pads = [fakePad(0, 'a'), fakePad(1, 'b', { rumble: false })];
});
await motors.turn();
const rumbles = await motors.evaluate(() => {
  const f = (v) => new Uint32Array(new Float32Array([v]).buffer)[0];
  window.rumbles = [];
  window.post([[0x50001, 0, f(1), f(0.5), 200], [0x50001, 4, f(1), f(0), 90000], [0x50001, 1, f(1), f(1), 100], [0x50001, 3, f(1), f(1), 100]]);
  window.post([[0x50001, 0, 0, 0, 0]]);
  return window.rumbles;
});
check(JSON.stringify(rumbles) === JSON.stringify([[0, 'dual-rumble', 1, 0.5, 200], ['phone', 5000], [0, 'reset']]), `rumble of a pad and the phone, a pad with no motor ignores it, a refusal too (${JSON.stringify(rumbles)})`);

// ---- menu focus ----

const focus = (actions) => page.evaluate((a) => {
  window.post(a.map((action) => [0x20002, action]));
  return document.activeElement.id || document.activeElement.tagName;
}, actions);
const walk = [];
for (let i = 0; i < 6; i++) walk.push(await focus([0]));
eq(walk.join(' '), 'b1 b2 b3 b4 b5 b1', 'Next goes through 5 buttons and wraps, past the text field');
eq(await focus([1]), 'b5', 'Previous wraps');
await page.evaluate(() => document.activeElement.blur());
eq(await focus([1]), 'b5', 'with no focus, Previous goes to the last one');
await page.evaluate(() => document.activeElement.blur());
eq(await focus([0]), 'b1', 'with no focus, Next goes to the first one');
const presses = await page.textContent('#presses');
await page.evaluate(() => document.activeElement.blur());
eq(await focus([6]), 'b1', 'with no focus, a press goes to the first one');
await page.focus('canvas');
eq(await focus([6]), 'b1', 'with the focus on the canvas too');
await sleep(100);
eq(await page.textContent('#presses'), presses, 'and it presses nothing');
eq(await focus([5]), 'b2', 'Right');
eq(await focus([3]), 'b4', 'Down');
eq(await focus([4]), 'b3', 'Left');
eq(await focus([2]), 'b1', 'Up');
eq(await focus([2]), 'b1', 'Up with nothing above stays');
// A press in the same post as a move acts on the focus of before it.
eq(await focus([0, 6]), 'b2', 'a press and a move in one post');
await sleep(100);
eq(await page.textContent('#presses'), 'b1', 'the press was of the button with the focus before the move');
await page.focus('#field');
eq(await focus([0, 3, 6]), 'field', 'nothing in a text field');

// ---- notches and facts ----

p = await page.turn(() => {
  const canvas = document.querySelector('canvas');
  const e = new WheelEvent('wheel', { bubbles: true, cancelable: true, deltaX: 100, deltaY: -200 });
  canvas.dispatchEvent(e);
  window.kept = e.defaultPrevented;
});
eq(hex(p[45]), hex(vector.get(45)), 'vector: notches');
check(await page.evaluate(() => window.kept), 'the wheel over the surface does not scroll the page');
eq(await page.evaluate(() => getComputedStyle(document.querySelector('canvas')).touchAction), 'none', 'a finger on the surface does not scroll the page');
const read = async (pg) => {
  await pg.evaluate(() => document.getElementById('read').click());
  await pg.waitForFunction(() => document.getElementById('host').textContent !== '');
  return pg.textContent('#host');
};
const learned = await read(page);
eq(learned.split('|')[0], 'cores yes pads yes touch-first no pointer-lock yes key-labels no', 'the facts of a browser with no Keyboard Map');
check(['KeyW\tw', 'KeyE\te', 'KeyA\ta'].every((l) => learned.includes(l)) && !learned.includes('F13'), `the learned labels (${JSON.stringify(learned.split('|')[1])})`);

const chrome = await open(() => {
  const map = new Map([['KeyQ', 'a'], ['KeyW', 'z']]);
  Object.defineProperty(navigator, 'keyboard', { value: { getLayoutMap: () => Promise.resolve(map) } });
});
const layout = await read(chrome);
eq(layout.split('|')[1], 'KeyQ\ta\nKeyW\tz', 'the labels of Keyboard Map');
check(layout.includes('key-labels yes'), 'the fact of Keyboard Map');

eq(await page.evaluate(async () => (await (await import('/devices.js')).devices()(148, 0, ''))[0]), 3, 'a free kind answers 3');

check(errors.length === 0, `no page error (${errors.join('; ')})`);
await browser.close();
server.close();
console.log(fails ? `devices: ${fails} checks failed` : 'devices: all checks passed');
process.exit(fails ? 1 : 0);
