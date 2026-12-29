// A rebinding form (game_rebind_app.roc): the new key works at once, its text is a save, and both
// are still there after the page loads again. Run by game_run.sh:
//   node game_rebind_web.mjs <www dir> <app.wasm>
import path from 'node:path';
import { check, done, open, sleep, until } from './game_page.mjs';

const [www, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const files = (name) => (name === '/' ? path.join(www, 'index.html') : name === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(name) ? path.join(www, name.slice(1)) : null);
const t = await open(files);
const { page } = t;
const shown = async () => (await sleep(120), await page.click('#show'), t.text('shown'));
const want = async (re, what) => {
  let got = '';
  check(await until(async () => re.test((got = await shown())), 10000), `${what} (${JSON.stringify(got)})`);
};
await page.waitForSelector('#show');
await want(/^0 nothing \[\]$/, 'no saved keys at the start');
await page.keyboard.press('Space');
await want(/^1 /, 'Space jumps');
await page.keyboard.press('KeyJ');
await want(/^1 /, 'J does not');
await page.click('#rebind');
await sleep(120);
await page.keyboard.press('KeyJ');
await want(/^1 nothing \[play\tjump\tSpace\tKeyJ\n\]$/, 'the form takes J, and that press does not jump');
await page.keyboard.press('KeyJ');
await want(/^2 /, 'J jumps');
await page.keyboard.press('Space');
await want(/^2 /, 'Space does not');
await page.click('#save');
await want(/^2 saved /, 'the keys are saved');
await page.reload();
await page.waitForSelector('#show');
await want(/^0 loaded \[play\tjump\tSpace\tKeyJ\n\]$/, 'the keys are there after a reload');
await page.keyboard.press('Space');
await want(/^0 /, 'Space still does not jump');
await page.keyboard.press('KeyJ');
await want(/^1 /, 'and J does');
check(t.errors.length === 0 && t.missing.size === 0, `no error (${[...t.errors, ...t.missing].join('; ')})`);
await t.close();
done();
