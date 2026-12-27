// `boink dev` of an app with `.export` in the browser (docs/design/static-export-design.md 7.4), run by
// scripts/dev-web.sh: node dev_export.mjs <url of the base> <app directory>. The app is that of
// tests/boink/site_export with a static text in the home page and in the page of the documents:
//   1. a page opened directly is its own file: text, title and head tags, and the app takes it as it is;
//   2. an edit of static text shows with no load, and the state of the page stays;
//   3. a link and Back after the edit show the new text, also of a page that was got before it;
//   4. an edit of a title loads the page again and shows the new title;
//   5. a page that crashes in the export shows the message over the last good page; then it goes;
//   6. a wrong URL, also by a link, is the not-found page.
// tests/boink/dev_export has the cases that need no browser. Exit 1 on a failed check.
import { readFileSync, writeFileSync } from 'node:fs';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [base, app] = [process.argv[2], process.argv[3]];
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} dev_export: ${what}`);
  if (!ok) fails++;
}
const edit = (file, from, to) => {
  const text = readFileSync(`${app}/${file}`, 'utf8');
  if (!text.includes(from)) throw new Error(`${file} has no ${from}`);
  writeFileSync(`${app}/${file}`, text.replace(from, to));
};
const until = async (probe) => {
  for (let i = 0; i < 1200; i++) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 25));
  }
  return false;
};
const doc = 'routes/docs/[slug]/Page.boink';

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(e.message));
page.on('console', (m) => m.type() === 'error' && !/404|^boink dev: build failed/.test(m.text()) && errors.push(m.text()));
const text = (sel) => page.evaluate((s) => document.querySelector(s)?.textContent ?? null, sel);
const ready = () => until(() => page.evaluate(() => window.app?.hydration));
const about = () => page.evaluate(() => [...document.querySelectorAll('meta[name=description]')].map((e) => e.content).join('|'));

await page.goto(`${base}/docs/intro`);
await ready();
check((await page.evaluate(() => window.app.hydration.hydrated && !window.app.hydration.error)) && (await text('#fixed'))?.includes('doc ONE'), 'a page opened directly is its file');
check((await page.title()) === 'Intro & <start>' && (await about()) === 'About Intro & <start>', 'it has its own title and head');
await page.click('#menu');
await page.click('#count');
await page.click('#count');
check(await until(async () => (await text('#count')) === '2'), 'the app runs');
// The pages of the links are got before a click; so the one of the home page is an old one after the edit.
await page.hover('#home');
await new Promise((r) => setTimeout(r, 300));
await page.evaluate(() => (window.before = true));
let t0 = Date.now();
edit(doc, 'doc ONE', 'doc TWO');
check(await until(async () => (await text('#fixed'))?.includes('doc TWO')), `an edit of static text shows (${Date.now() - t0} ms)`);
check((await page.evaluate(() => window.before)) === true && (await text('#count')) === '2' && (await text('#opened')) === 'Open', 'with no load, and the state stays');
edit('routes/Page.boink', 'home ONE', 'home TWO');
await until(async () => (await (await fetch(`${base}/`)).text()).includes('home TWO'));
await new Promise((r) => setTimeout(r, 300));
await page.click('#home');
check(await until(async () => (await text('#home-text'))?.includes('home TWO')), 'a link shows the new text of a page got before');
check((await page.evaluate(() => window.before)) === true && (await text('#opened')) === 'Open', 'the link loads no page');
edit(doc, 'doc TWO', 'doc THREE');
await until(async () => (await (await fetch(`${base}/docs/intro`)).text()).includes('doc THREE'));
await new Promise((r) => setTimeout(r, 300));
await page.goBack();
check(await until(async () => (await text('#fixed'))?.includes('doc THREE')), 'Back shows the new text');
check((await page.title()) === 'Intro & <start>' && (await about()) === 'About Intro & <start>', 'and the title and head of the page');

edit('Nav.roc', 'title: "Intro & <start>"', 'title: "Begin"');
check(await until(async () => (await page.title()) === 'Begin' && (await text('h1')) === 'Begin' && (await about()) === 'About Begin'), 'an edit of a title shows, in the head too');
await ready();

edit(doc, 'init = |_| { n: 0 }', 'init = |p| if (p.slug == "loads") { crash "no data" } else { n: 0 }');
check(await until(async () => (await text('#boink-dev-overlay'))?.includes('EXPORT CRASH')), 'a page that crashes in the export is told over the page');
check((await text('h1')) === 'Begin', 'the last good page stays under it');
edit(doc, 'init = |p| if (p.slug == "loads") { crash "no data" } else { n: 0 }', 'init = |_| { n: 0 }');
check(await until(async () => (await text('#boink-dev-overlay')) === null), 'and the message goes with the crash');

const r = await page.goto(`${base}/docs/typo`);
check(r.status() === 404, `a wrong URL has the status 404 (${r.status()})`);
await ready();
const wrong = await text('#app');
await page.goto(`${base}/docs/intro`);
await ready();
await page.click('#typo');
check(await until(async () => (await text('#app')) === wrong && page.url().endsWith('/docs/typo')), 'a wrong link shows the same page as the wrong URL');
check(errors.length === 0, `no page error or console error (${errors.join('; ')})`);
await browser.close();
process.exit(fails ? 1 : 0);
