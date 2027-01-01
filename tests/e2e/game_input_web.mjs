// Keyboard, mouse, touch, a virtual button and a gamepad through to the game of game_input_app.roc:
// the numbers on the page and the pixels of the square. Also the release of all of them on a lost
// focus, in a hidden tab and when the gamepad goes away, and the device that a page on a phone and
// on a desktop shows before any input. Run by game_run.sh:
//   node game_input_web.mjs <www dir> <app.wasm>
import path from 'node:path';
import { check, clock, done, gamepads, open, sleep, tabs, until } from './game_page.mjs';

const [www, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const files = (name) => (name === '/' ? path.join(www, 'index.html') : name === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(name) ? path.join(www, name.slice(1)) : null);
const t = await open(files, { init: [clock, gamepads, tabs], context: { hasTouch: true } });
const { page } = t;
const cdp = await page.context().newCDPSession(page);

// `Kit.loop` writes the page at most every 100 ms, so 8 frames show the last change.
const state = async () => {
  await t.frames(8);
  const [x, y, fires, clicks, buttons, steps] = (await t.text('state')).split(' ').map(Number);
  return { x, y, fires, clicks, buttons, steps };
};
const paused = async () => (await t.frames(8), (await t.text('paused')) === 'paused');
const ready = await until(async () => (await t.frames(1), (await t.text('status')) === 'ready'));
check(ready, `the game loads (${await t.text('status')})`);
check(!(await page.evaluate(() => crossOriginIsolated)), 'the page needs no COOP and COEP');
check(await until(async () => (await t.frames(1), await page.evaluate(() => (window.boinkFrames?.length ?? 0) > 3))), 'the game draws');
const box = await page.locator('canvas').boundingBox();
const at = (x, y) => ({ x: box.x + x, y: box.y + y });
// Whether the picture has the square at a place of the world, and not at another one.
const square = async (s) => {
  const [p, away] = await page.evaluate((at) => window.boinkPresented(at), [[s.x / 640, s.y / 360], [((s.x + 200) % 600) / 640 + 0.01, s.y / 360]]);
  return p[0] === 255 && away[0] === 0;
};
let was = await state();
check(was.x === 320 && was.y === 180 && (await square(was)), 'the square starts in the middle of the picture');

// ---- keyboard

// The way of the square in `n` frames with `down` held, and in 10 more after `up`.
async function held(down, up, n = 30) {
  const a = await state();
  await down();
  await t.frames(n);
  const b = await state();
  await up();
  const c = await state();
  await t.frames(10);
  const d = await state();
  return { dx: b.x - a.x, dy: b.y - a.y, after: Math.abs(d.x - c.x) + Math.abs(d.y - c.y), end: d };
}
const key = (name) => [() => page.keyboard.down(name), () => page.keyboard.up(name)];
let way = await held(...key('KeyD'));
check(way.dx > 80 && way.dx < 130 && way.dy === 0 && way.after === 0, `D moves to the right (${way.dx}), and stops with the key`);
check(await square(way.end), 'the picture shows the square at its new place');
way = await held(...key('ArrowUp'));
check(way.dy < -80 && way.dx === 0 && way.after === 0, `the arrow up moves up (${way.dy})`);
was = await state();
await page.keyboard.down('Space');
await t.frames(20);
await page.keyboard.up('Space');
check((await state()).fires === was.fires + 1, 'Space held for 20 frames fires once');
await page.keyboard.press('Space');
check((await state()).fires === was.fires + 2, 'a tap between two frames fires');

// ---- mouse and the virtual button

was = await state();
await page.mouse.click(at(100, 100).x, at(100, 100).y);
check((await state()).clicks === was.clicks + 1, 'a click on the canvas counts');
await page.mouse.click(box.x + 700, box.y + 100);
check((await state()).clicks === was.clicks + 1, 'a click off the canvas does not count');
await page.click('#pad-button');
let now = await state();
check(now.buttons === was.buttons + 1 && now.clicks === was.clicks + 1, 'a click on the element with data-control presses its button');

// ---- touch

const finger = (type, ...points) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: points.map((p) => ({ ...at(p[0], p[1]), id: p[2] ?? 0 })) });
was = await state();
way = await held(
  async () => (await finger('touchStart', [100, 200]), await t.frames(1), await finger('touchMove', [180, 200])),
  () => finger('touchEnd'),
);
check(way.dx > 80 && way.dy === 0 && way.after === 0, `a drag in the left half moves the square (${way.dx}), and the lift stops it`);
await finger('touchStart', [500, 200]);
await t.frames(2);
await finger('touchEnd');
now = await state();
check(now.fires === was.fires + 1, 'a tap in the right half fires');
way = await held(
  async () => {
    await finger('touchStart', [100, 200, 1]);
    await t.frames(1);
    await finger('touchMove', [40, 200, 1]);
    await t.frames(1);
    await finger('touchStart', [40, 200, 1], [500, 200, 2]);
  },
  async () => (await finger('touchEnd')),
);
check(way.dx < -80 && way.end.fires === now.fires + 1, `a second finger fires while the first one moves (${way.dx})`);
const tap = async (x, y) => (await finger('touchStart', [x, y]), await t.frames(2), await finger('touchEnd'), await t.frames(2));
await tap(620, 20);
check(await paused(), 'a tap on the corner pauses');
was = await state();
await tap(620, 20);
check(!(await paused()) && (await state()).fires === was.fires, 'a second tap goes on, and fires nothing');
await page.tap('#pad-button');
check((await state()).buttons === was.buttons + 1, 'a tap on the element with data-control presses its button');

// ---- gamepad

await page.evaluate(() => padConnect());
await t.frames(3);
way = await held(
  () => page.evaluate(() => padStick(-1, 0)),
  () => page.evaluate(() => padStick(0, 0)),
);
check(way.dx < -80 && way.after === 0, `the stick moves the square (${way.dx})`);
was = await state();
const button = async (b) => (await page.evaluate((b) => padButton(b, true), b), await t.frames(3), await page.evaluate((b) => padButton(b, false), b), await t.frames(3));
await button(0);
check((await state()).fires === was.fires + 1, 'the South button fires once');
check((await page.evaluate(() => rumbles.length)) === 1 && (await page.evaluate(() => rumbles[0].strongMagnitude)) === 1, 'and the gamepad shakes');
await button(9);
check(await paused(), 'Start pauses');
await button(9);
check(!(await paused()), 'Start goes on');

// ---- a lost focus

// The focus goes while `down` is held. No event of the release reaches the page before it is back.
async function blurred(down, up, name) {
  await down();
  await t.frames(10);
  await page.evaluate(() => window.dispatchEvent(new Event('blur')));
  const a = await state();
  await t.frames(30);
  const b = await state();
  await page.evaluate(() => window.dispatchEvent(new Event('focus')));
  await t.frames(10);
  const c = await state();
  await up();
  await t.frames(2);
  check(a.x === b.x && a.y === b.y, `a lost focus stops the square: ${name} (${a.x} to ${b.x})`);
  return { b, c };
}
await blurred(...key('KeyD'), 'a key');
check((await held(...key('KeyA'))).dx < -80, 'the keys work again with the focus');
await blurred(
  async () => (await finger('touchStart', [100, 200]), await t.frames(1), await finger('touchMove', [20, 200])),
  () => finger('touchEnd'),
  'a finger',
);
const stick = await blurred(
  () => page.evaluate(() => padStick(1, 0)),
  () => page.evaluate(() => padStick(0, 0)),
  'the stick',
);
check(stick.c.x > stick.b.x, 'a stick that is still pushed moves again when the focus is back');

// ---- a hidden tab

await page.keyboard.down('KeyA');
await t.frames(10);
await page.evaluate(() => setHidden(true));
was = await state();
// A browser gives a hidden tab no frame. 10 s pass.
await page.evaluate(() => testPass(10000));
await page.evaluate(() => setHidden(false));
await t.frames(1);
now = await state();
// 9 frames of one step each, and at most `max_steps` for the time that passed.
check(now.steps - was.steps <= 9 + 5, `no run of steps after 10 s in a hidden tab (${now.steps - was.steps})`);
check(now.x === was.x, `the key that was held when the tab hid is up (${was.x} to ${now.x})`);
await page.keyboard.up('KeyA');
check((await held(...key('KeyD'))).dx > 80, 'and the game goes on');

// ---- a gamepad that goes away

await page.evaluate(() => padStick(1, 0));
await t.frames(10);
await page.evaluate(() => padGone());
check(await paused(), 'a gamepad that goes away pauses the game');
was = await state();
await t.frames(10);
check((await state()).x === was.x, 'and its stick is not held');
await page.keyboard.press('Escape');
await t.frames(2);
way = await state();
await t.frames(20);
now = await state();
check(!(await paused()) && now.x === way.x && now.steps > way.steps, 'the game goes on with no stick');
await page.evaluate(() => padConnect());
await t.frames(3);
await button(0);
check((await state()).fires === now.fires + 1, 'the gamepad that comes back works');

check(t.errors.length === 0 && t.missing.size === 0, `no error (${[...t.errors, ...t.missing].join('; ')})`);
await t.close();

// ---- the device before any input

// The mark of the touch controls at (30, 30), after some frames.
const touchMark = async (g) => (await g.frames(8), (await g.page.evaluate(() => window.boinkPresented([[30 / 640, 30 / 360]])))[0][0] === 255);
const start = async (context, args) => {
  const g = await open(files, { init: [clock, gamepads, tabs], context, args });
  check(await until(async () => (await g.frames(1), (await g.text('status')) === 'ready')), 'the game loads');
  check(await until(async () => (await g.frames(1), await g.page.evaluate(() => (window.boinkFrames?.length ?? 0) > 3))), 'the game draws');
  return g;
};
const desktop = await start({});
check(!(await touchMark(desktop)), 'a desktop starts with the keyboard');
await desktop.close();
// Chromium's touch emulation makes the finger the main pointer, so the laptop is set up in Blink:
// a fine main pointer (4) and a coarse one (2) beside it.
const laptop = await start({}, ['--blink-settings=primaryPointerType=4,availablePointerTypes=6']);
const has = (q) => laptop.page.evaluate((q) => matchMedia(q).matches, q);
check((await has('(pointer: fine)')) && (await has('(any-pointer: coarse)')), 'the laptop of the test has both pointers');
check(!(await touchMark(laptop)), 'a laptop with a touch screen and a mouse starts with the keyboard');
await laptop.close();
const phone = await start({ hasTouch: true, isMobile: true });
check(await touchMark(phone), 'a phone starts with touch, before any input');
await phone.page.evaluate(() => padConnect());
check(await touchMark(phone), 'a connected gamepad does not take over before its first press');
await phone.page.evaluate(() => padButton(0, true));
await phone.frames(3);
await phone.page.evaluate(() => padButton(0, false));
check(!(await touchMark(phone)), 'its first press takes over');
check(phone.errors.length === 0, `no error on the phone (${phone.errors.join('; ')})`);
await phone.close();
done();
