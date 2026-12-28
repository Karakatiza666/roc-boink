// `boink dev` of an app whose component files import packages: node js_bundle_dev.mjs <boink> <roc> <a copy of
// tests/js_bundle/app> <port>. Run by scripts/js-bundle.sh. It edits the files of the copy:
//   1. the components run, with their stylesheets;
//   2. an edit of a file in a directory, which only a component file imports, loads the page again;
//   3. an import of a missing package shows the message over the last good page;
//   4. the package comes, with no edit of the app, and the page is good again.
// Exit 1 on a failed check.
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { spawn } from 'node:child_process';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [boink, roc, app, port] = process.argv.slice(2);
let fails = 0;
let said = '';
const dev = spawn(boink, ['dev', `--roc=${roc}`, `--port=${port}`, '--max-seconds=240', `${app}/app.roc`], { env: { ...process.env, PATH: process.env.PATH_OF_BOINK } });
process.on('exit', () => dev.kill('SIGINT'));
for (const s of [dev.stdout, dev.stderr]) s.on('data', (d) => (said += d));
async function is(what, probe) {
  const start = Date.now();
  while (Date.now() - start < 30000) {
    if (await Promise.resolve().then(probe).catch(() => false)) return console.log(`PASS js_bundle_dev: ${what} (${Date.now() - start} ms)`);
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL js_bundle_dev: ${what}\n${said}`);
}
const edit = (file, from, to) => writeFileSync(`${app}/${file}`, readFileSync(`${app}/${file}`, 'utf8').replace(from, to));

await is('the server runs', () => /build 1 ok/.test(said));
const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
await page.goto(said.match(/http:\S+/)[0]);
const html = () => page.evaluate(() => document.documentElement.outerHTML + [...document.querySelectorAll('*')].map((n) => n.shadowRoot?.innerHTML ?? '').join());
await is('the package draws', async () => (await page.locator('#lines').innerText()).startsWith('lines 1'));
await is('its stylesheet has its effect', async () => (await page.locator('.acme-lines').getAttribute('data-width')) === '123px');
await is('the file of a directory', () => page.locator('[title="from lib"]').count());
edit('lib/label.js', 'from lib', 'new lib');
await is('an edit of it is on the page', () => page.locator('[title="new lib"]').count());
writeFileSync(`${app}/lib/label.js`, "import { late } from 'comes-late';\nexport const label = late;\n");
await is('a missing package: the message is on the page', async () => (await html()).includes('npm install comes-late'));
await is('the last good page stays', () => page.locator('[title="new lib"]').count());
// No edit waits for a build, so only the new package can start one.
await new Promise((r) => setTimeout(r, 1000));
mkdirSync(`${app}/node_modules/comes-late`);
writeFileSync(`${app}/node_modules/comes-late/index.js`, "export const late = 'late lib';\n");
await is('the package comes', () => page.locator('[title="late lib"]').count());
await browser.close();
process.exit(fails ? 1 : 0);
