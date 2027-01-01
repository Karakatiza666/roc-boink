// The kept model of `boink dev` on a routed app (tests/boink/dev_keep/routed, a copy), run by
// scripts/dev-web.sh: node dev_keep_web.mjs <url> <app dir> <log of boink dev>
//   1. state and a package's `Theme` stay over an edit of a template;
//   2. a reload at another address keeps them and shows the page of that address;
//   3. with no codec for `Theme`, the reason is told once: not again at a refresh of the page.
import { readFileSync, writeFileSync } from 'node:fs';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [url, dir, log] = process.argv.slice(2);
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

await page.goto(url);
await shows('#home', 'Home');
await page.click('#inc');
await page.click('#dark');
await page.click('#to-about');
// A `{#if}` is code: a build and a new page (a markup edit alone is level 2, with no build).
edit(`${dir}/routes/about/Page.boink`, '</section>', '\t{#if Bool.True}<p id="built">built</p>{/if}\n</section>');
check(await shows('#built', 'built'), 'the template edit reaches the page');
check((await text('#inc')) === '1' && (await text('#theme')) === 'dark', 'the count and the theme stay over the build');
check(await until(() => lines(/boink dev: kept \(\d+ bytes\)/) === 1), 'the terminal says kept');

await page.goto(new URL('posts/7', url).href);
check(await shows('#post', 'Post 7'), 'a load at another address shows its page');
check((await text('#inc')) === '1' && (await text('#theme')) === 'dark', 'and keeps the count and the theme');
check(new URL(page.url()).pathname === '/posts/7', 'the address stays');

edit(`${dir}/shared/Theme.roc`, '\tencoder_for : _\n\tparser_for : _\n', '');
// The template edit starts the build: boink dev does not watch a package with no template.
edit(`${dir}/routes/about/Page.boink`, '{#if Bool.True}', '{#if Bool.False}');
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
