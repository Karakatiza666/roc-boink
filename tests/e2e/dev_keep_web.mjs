// The kept model of `boink dev` on a routed app (a copy of tests/boink/dev_keep/routed, or of that
// with wrapped/app.roc: `Routes.Model` inside a record), run by scripts/dev-web.sh:
// node dev_keep_web.mjs <url> <app dir> <log of boink dev> [wrapped]
//   1. state, a package's `Theme` and a `Form` in the page stay over an edit of a template, and at
//      a reload of the same address;
//   2. a reload at another address keeps the state outside the page and shows that address's page;
//   3. an edit of a package with no template starts a build. With no codec for `Theme`, the reason
//      is told once: not again at a refresh of the page.
import { readFileSync, writeFileSync } from 'node:fs';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [url, dir, log, wrapped] = process.argv.slice(2);
let fails = 0;

function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} dev keep: ${what}`);
  if (!ok) fails++;
}

async function until(probe) {
  const end = Date.now() + 60000;
  while (Date.now() < end) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 50));
  }
  return false;
}

function edit(file, from, to) {
  const text = readFileSync(file, 'utf8');
  if (!text.includes(from)) throw new Error(`${file} has no ${from}`);
  writeFileSync(file, text.replace(from, to));
}

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const text = (sel) => page.evaluate((s) => document.querySelector(s)?.textContent ?? null, sel);
const lines = (re) => readFileSync(log, 'utf8').split('\n').filter((l) => re.test(l)).length;
const shows = (sel, want) => until(async () => (await text(sel)) === want);

// What stays outside the page state: the root layout's fields, and in wrapped/ the app's own.
const outer = async () =>
  (await text('#inc')) === '1' && (await text('#theme')) === 'dark' && (!wrapped || (await text('#shell')) === '1');
const form = async () => (await page.inputValue('#title')) === 'Hi' && (await text('#issues')) === '0';
const at = (path) => new URL(path, url).href;

await page.goto(url);
await shows('#home', 'Home');
await page.click('#inc');
await page.click('#dark');
if (wrapped) await page.click('#shell');
await page.goto(at('new'));
// The first load of `new` is a fresh page state over a kept model.
check(await until(async () => (await text('#issues')) === '0' && (await outer())), 'a load at another address keeps the state');
await page.fill('#title', 'Hi');
await page.click('#touch');
// A `{#if}` is code: a build and a new page (a markup edit alone is level 2, with no build).
edit(`${dir}/routes/new/Page.boink`, '</section>', '\t{#if Bool.True}<p id="built">built</p>{/if}\n</section>');
check(await shows('#built', 'built'), 'the template edit reaches the page');
check(await until(async () => (await form()) && (await outer())), 'the form and the state stay over the build');
check(await until(() => lines(/boink dev: kept \(\d+ bytes\)/) >= 2), 'the terminal says kept');

await page.reload();
check(await until(async () => (await form()) && (await outer())), 'a reload of the same address keeps the page state');

await page.goto(at('posts/7'));
check(await shows('#post', 'Post 7'), 'a load at another address shows its page');
check(await until(outer), 'and keeps the state outside the page');
await page.waitForTimeout(500);
check(new URL(page.url()).pathname === '/posts/7' && (await text('#post')) === 'Post 7', 'the address stays');
check((await page.title()) !== 'New', 'and nothing of the kept page: not its title');

edit(`${dir}/shared/Theme.roc`, '\tencoder_for : _\n\tparser_for : _\n', '');
const notKept = /boink dev: not kept: no JSON codec for `Theme`/;
check(await until(() => lines(notKept) === 1), 'no codec: the terminal says why');
check(await until(async () => (await text('#boink-dev-notice'))?.includes('`Theme`')), 'and the page shows it');
for (let k = 0; k < 2; k++) {
  await page.reload();
  await shows('#post', 'Post 7');
  await page.waitForTimeout(1000);
}
check(lines(notKept) === 1, `two refreshes say nothing more (${lines(notKept)} lines)`);
check((await text('#boink-dev-notice')) === null, 'and show no notice');

await browser.close();
process.exit(fails ? 1 : 0);
