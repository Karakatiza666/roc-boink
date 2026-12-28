// `boink dev` of an app that names files of npm packages: node npm_files_dev.mjs <boink> <roc> <a copy of
// tests/npm_files/app with its packages> <port>. Run by scripts/npm-files.sh. It edits the files of the copy:
//   1. the files of the packages are on the page, and no other file of node_modules/ is served;
//   2. a changed picture and a changed stylesheet of a package are on the page;
//   3. an edit of the template names a file for the first time;
//   4. a missing file shows the message over the last good page, and the page is good when the file comes.
// Exit 1 on a failed check.
import { readFileSync, writeFileSync } from 'node:fs';
import { spawn } from 'node:child_process';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [boink, roc, app, port] = process.argv.slice(2);
let fails = 0;
let said = '';
const icons = 'node_modules/@acme/icons';
// It is there from the start, so that only the edit of the template can bring it into the site.
writeFileSync(`${app}/${icons}/new.svg`, '<svg xmlns="http://www.w3.org/2000/svg" width="31" height="31"/>\n');
const dev = spawn(boink, ['dev', `--roc=${roc}`, `--port=${port}`, '--max-seconds=240', `${app}/app.roc`]);
process.on('exit', () => dev.kill('SIGINT'));
for (const s of [dev.stdout, dev.stderr]) s.on('data', (d) => (said += d));
async function is(what, probe) {
  const start = Date.now();
  while (Date.now() - start < 30000) {
    if (await Promise.resolve().then(probe).catch(() => false)) return console.log(`PASS npm_files_dev: ${what} (${Date.now() - start} ms)`);
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL npm_files_dev: ${what}\n${said}`);
}
const edit = (file, from, to) => writeFileSync(`${app}/${file}`, readFileSync(`${app}/${file}`, 'utf8').replace(from, to));

await is('the server runs', () => /build 1 ok/.test(said));
const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const url = said.match(/http:\S+/)[0];
await page.goto(url);
const width = (selector) => page.locator(selector).evaluate((e) => e.naturalWidth);
const color = () => page.locator('#type').evaluate((e) => getComputedStyle(e).color);
const html = () => page.evaluate(() => document.documentElement.outerHTML + [...document.querySelectorAll('*')].map((n) => n.shadowRoot?.innerHTML ?? '').join());
await is('a picture', async () => (await width('#sun')) === 11);
await is('a stylesheet of a package', async () => (await color()) === 'rgb(1, 2, 3)');
await is('a stylesheet of www/', () => page.locator('#own').evaluate(async (e) => (await fetch(getComputedStyle(e).backgroundImage.match(/url\("(.*)"\)/)[1])).ok));
const root = new URL(url).origin;
for (const p of [`/${icons}/sun.svg`, `/_boink/${icons}/sun.svg`, `/_boink/..%2f..%2f..%2f..%2f${icons}%2fsun.svg`, '/_boink/none.12345678.svg', '/packages/_boink/none.svg'])
  await is(`${p} is not served`, async () => !(await (await fetch(root + p)).text()).includes('<svg'));

edit(`${icons}/sun.svg`, 'width="11"', 'width="21"');
await is('a change of a named file', async () => (await width('#sun')) === 21);
edit('node_modules/type/css/base.css', 'rgb(1, 2, 3)', 'rgb(4, 5, 6)');
await is('a change of a stylesheet that a stylesheet imports', async () => (await color()) === 'rgb(4, 5, 6)');
edit('Page.boink', '<img id="sun" src="node_modules/@acme/icons/sun.svg"', '<img id="sun" src="node_modules/@acme/icons/sun%202x.svg"');
await is('an edit of the template: a named file in another attribute', async () => (await width('#sun')) === 24);
edit('Page.boink', '<img id="sun" src="node_modules/@acme/icons/sun%202x.svg"', '<img id="sun" src="node_modules/@acme/icons/new.svg"');
await is('an edit that names a file for the first time', async () => (await width('#sun')) === 31);
edit('Page.boink', 'icons/new.svg', 'icons/late.svg');
await is('a missing file: the message is on the page', async () => (await html()).includes('has no file `late.svg`'));
await is('the last good page stays', async () => (await width('#sun')) === 31);
// No edit waits for a build, so only the file can start one.
await new Promise((r) => setTimeout(r, 1000));
writeFileSync(`${app}/${icons}/late.svg`, '<svg xmlns="http://www.w3.org/2000/svg" width="41" height="41"/>\n');
await is('the file comes', async () => (await width('#sun')) === 41);
await browser.close();
process.exit(fails ? 1 : 0);
