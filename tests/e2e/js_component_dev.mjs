// `boink dev` of an app with components of `.js` files: node js_component_dev.mjs <boink> <roc> <a copy of
// examples/js> <port>. Run by scripts/js-component.sh. It edits the files of the copy:
//   1. the components run;
//   2. an edit of Chart.js loads the page again with the new file;
//   3. a Chart.js that is no component shows the message over the last good page, and a good one takes it away.
// Exit 1 on a failed check.
import { readFileSync, writeFileSync } from 'node:fs';
import { spawn } from 'node:child_process';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [boink, roc, app, port] = process.argv.slice(2);
let fails = 0;
let said = '';
const dev = spawn(boink, ['dev', `--roc=${roc}`, `--port=${port}`, '--max-seconds=240', `${app}/app.roc`]);
process.on('exit', () => dev.kill('SIGINT'));
for (const s of [dev.stdout, dev.stderr]) s.on('data', (d) => (said += d));
async function is(what, probe) {
  for (let i = 0; i < 2400; i++) {
    try {
      if (await probe()) return console.log(`PASS js_component_dev: ${what}`);
    } catch {}
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL js_component_dev: ${what}\n${said}`);
}
const edit = (from, to) => writeFileSync(`${app}/Chart.js`, readFileSync(`${app}/Chart.js`, 'utf8').replace(from, to));

await is('the server runs', () => /build 1 ok/.test(said));
const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
await page.goto(said.match(/http:\S+/)[0]);
const width = () => page.locator('.chart rect').first().getAttribute('width');
await is('the chart runs', async () => (await width()) === '30');
await page.locator('#dark label').click();
await is('the web component runs', () => page.locator('main.dark').count());
edit('width: 30', 'width: 20');
await is('an edit of the file is on the page', async () => (await width()) === '20');
edit('export default', 'export const chart =');
await is('a file without a default export: the message is on the page', async () => (await page.evaluate(() => document.documentElement.outerHTML + [...document.querySelectorAll('*')].map((n) => n.shadowRoot?.innerHTML ?? '').join())).includes('Chart.js` has no default export'));
await is('the last good page stays', async () => (await width()) === '20');
edit('export const chart =', 'export default');
edit('width: 20', 'width: 25');
await is('a good file again', async () => (await width()) === '25');
await browser.close();
process.exit(fails ? 1 : 0);
