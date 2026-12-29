// A rebinding form (game_rebind_app.roc): the new key works at once, its text is a save, and both
// are still there after the page loads again. Run by game_run.sh:
//   node game_rebind_web.mjs <www dir> <app.wasm>
import path from 'node:path';
import { check, done, gamepads, open, sleep, until } from './game_page.mjs';

const [www, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const files = (name) => (name === '/' ? path.join(www, 'index.html') : name === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(name) ? path.join(www, name.slice(1)) : null);
const t = await open(files, { init: [gamepads] });
const { page } = t;
const shown = async () => (await sleep(120), await page.click('#show'), t.text('shown'));
const button = async (b) => {
  await page.evaluate((b) => padButton(b, true), b);
  await sleep(150);
  await page.evaluate((b) => padButton(b, false), b);
  await sleep(150);
};
// A game that loads takes no key.
const ready = async () => check(await until(async () => (await t.text('status')) === 'ready'), 'the game loads');
const want = async (re, what) => {
  let got = '';
  check(await until(async () => re.test((got = await shown())), 10000), `${what} (${JSON.stringify(got)})`);
};
await ready();
await want(/^0 nothing \[\]$/, 'no saved keys at the start');
await page.keyboard.press('Space');
await want(/^1 /, 'Space jumps');
await page.keyboard.press('KeyJ');
await want(/^1 /, 'J does not');
await page.click('#rebind');
await sleep(120);
await page.keyboard.press('KeyJ');
await want(/^1 nothing \[play\tjump\t0\tSpace\tKeyJ\n\]$/, 'the form takes J, and that press does not jump');
await page.keyboard.press('KeyJ');
await want(/^2 /, 'J jumps');
await page.keyboard.press('Space');
await want(/^2 /, 'Space does not');
await page.click('#save');
await want(/^2 saved /, 'the keys are saved');
await page.reload();
await ready();
await want(/^0 loaded \[play\tjump\t0\tSpace\tKeyJ\n\]$/, 'the keys are there after a reload');
await page.keyboard.press('Space');
await want(/^0 /, 'Space still does not jump');
await page.keyboard.press('KeyJ');
await want(/^1 /, 'and J does');
// West of the gamepad in place of J.
await page.evaluate(() => padConnect());
await page.click('#rebind');
await sleep(120);
await button(2);
await want(/^1 loaded \[play\tjump\t0\tSpace\tPadWest\n\]$/, 'the form takes a gamepad button, and that press does not jump');
await button(2);
await want(/^2 /, 'the button jumps');
await page.keyboard.press('KeyJ');
await want(/^2 /, 'J does not');
await page.click('#save');
await want(/^2 saved /, 'the button is saved');
await page.reload();
await ready();
await want(/^0 loaded \[play\tjump\t0\tSpace\tPadWest\n\]$/, 'the button is there after a reload');
await page.evaluate(() => padConnect());
await sleep(150);
await button(2);
await want(/^1 /, 'and jumps');
check(t.errors.length === 0 && t.missing.size === 0, `no error (${[...t.errors, ...t.missing].join('; ')})`);
await t.close();
done();
