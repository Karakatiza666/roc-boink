// saves.js (core Saves, kind 159) in Chromium, on tests/spec/saves.roc: a 10 MB value over a
// reload, a broken write, a full quota, two tabs, a closed and a crashed tab, a killed browser and
// a browser without storage.
//   node saves_web.mjs <www dir> <app.wasm> <work dir>
// Exit 1 on a failed check.
import http from 'node:http';
import { mkdirSync, readFileSync, rmSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [dir, wasm, work] = process.argv.slice(2, 5).map((f) => path.resolve(f));
let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  if (p === '/sandboxed') return void res.writeHead(200, { 'content-type': 'text/html', 'content-security-policy': 'sandbox allow-scripts' }).end('<p>sandboxed');
  const file = p === '/' ? path.join(dir, 'index.html') : p === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(p) ? path.join(dir, p.slice(1)) : null;
  try {
    res.writeHead(200, { 'content-type': { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html' }[path.extname(file || '')] ?? 'text/plain', 'cache-control': 'no-store', 'access-control-allow-origin': '*' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end('no');
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const url = `http://127.0.0.1:${server.address().port}/`;

// The errors of the pages of `context`, without the ones a check causes on purpose.
const errors = [];
function watch(page) {
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && !/favicon|404|boink: saves:/.test(m.text()) && errors.push(m.text()));
  return page;
}
async function open(context) {
  const page = watch(await context.newPage());
  await page.goto(url);
  await page.waitForSelector('#out', { state: 'attached' });
  return page;
}

// Press `button` of the app with these fields and give the answer.
async function app(page, button, name = '', value = '', size = '') {
  await page.fill('#name', name);
  await page.fill('#value', value);
  await page.fill('#size', size);
  await page.getByRole('button', { name: button, exact: true }).click();
  await page.waitForFunction(() => !['', 'asked'].includes(document.getElementById('out').textContent), null, { timeout: 60000 });
  return page.textContent('#out');
}

// The add-on itself in `page`, as runtime.js calls it: `saves(num, name, bytes)`.
const load = (page) =>
  page.evaluate(async () => {
    const { saves } = await import('/saves.js');
    const handler = saves(null, '/app.wasm:');
    window.saves = (num, name, body = new Uint8Array()) => handler(159, num, `${name}\tboink:core.Saves`, body);
    // A value as `N x B`, or why it is empty.
    window.shown = async (name) => {
      const [status, , bytes] = await window.saves(0, name);
      if (status !== 200) return `status ${status}`;
      return bytes.every((b) => b === bytes[0]) ? `${bytes.length} x ${bytes[0]}` : 'mixed bytes';
    };
  });
const MB = 1 << 20;

const profile = path.join(work, 'profile');
rmSync(profile, { recursive: true, force: true });
mkdirSync(profile, { recursive: true });
const launch = (userDataDir) => chromium.launchPersistentContext(userDataDir, { env: browserEnv() });
let context = await launch(profile);
let page = await open(context);

// ---- the calls through the app ----
check((await app(page, 'Read', 'slot')) === 'missing', 'a read of a name that was never written is missing');
check((await app(page, 'Write', 'slot', 'hello')) === 'written', 'a write');
check((await app(page, 'Read', 'slot')) === 'read hello', 'a read gives the written bytes');
check((await app(page, 'Write', 'slot', 'bye')) === 'written' && (await app(page, 'Read', 'slot')) === 'read bye', 'a write replaces the value');
check((await app(page, 'Write', 'empty')) === 'written' && (await app(page, 'Read', 'empty')) === 'read ', 'an empty value is a value');
for (const name of ['B', 'a b', '.', '\u{1f600}', '\uff21', 'x'.repeat(100), '\u{1f600}'.repeat(100)]) await app(page, 'Write', name, 'n');
const listed = await app(page, 'List');
const names = ['.', 'B', 'a b', 'empty', 'slot', 'x'.repeat(100), '\uff21', '\u{1f600}', '\u{1f600}'.repeat(100)];
const sizes = [1, 1, 1, 0, 3, 1, 1, 1, 1];
const want = `list: ${names.map((n, i) => `${n} ${sizes[i]} now`).join(', ')}`;
check(listed === want, `list gives every name in the order of its code points, with size and time (${listed.slice(0, 80)})`);
for (const [name, what] of [['', 'empty'], ['a/b', 'a slash'], ['a\\b', 'a backslash'], ['x'.repeat(101), '101 characters']]) {
  const out = await app(page, 'Write', name, 'n');
  check(out.startsWith('failed core.Saves: a name is 1 to 100 characters'), `a name with ${what} is refused (${out})`);
}
check((await app(page, 'Remove', 'slot')) === 'removed' && (await app(page, 'Read', 'slot')) === 'missing', 'remove');
check((await app(page, 'Remove', 'slot')) === 'removed', 'removing a name that is not there is Ok');
check((await app(page, 'Write twice', 'two', 'second')) === 'written' && (await app(page, 'Read', 'two')) === 'read second', 'of two writes at once the one asked last wins');
await app(page, 'Write', 'cancel', 'old');
await page.fill('#name', 'cancel');
await page.fill('#value', 'new');
await page.getByRole('button', { name: 'Write and cancel' }).click();
await page.waitForTimeout(500);
const canceled = await app(page, 'Read', 'cancel');
check(canceled === 'read new', `a write whose task is canceled still happens (${canceled})`);

// ---- 10 MB over a reload and over a new browser ----
check((await app(page, 'Write', 'big', 'k', `${10 * MB}`)) === 'written', 'a write of 10 MB');
await page.reload();
await page.waitForSelector('#out', { state: 'attached' });
check((await app(page, 'Read', 'big')) === `read ${10 * MB} x k`, '10 MB survive a reload');
await context.close();
context = await launch(profile);
page = await open(context);
check((await app(page, 'Read', 'big')) === `read ${10 * MB} x k`, '10 MB survive a new browser on the same profile');

// ---- a write that is broken off ----
await load(page);
const aborted = await page.evaluate(async (MB) => {
  await window.saves(1, 'slot', new Uint8Array(MB).fill(1));
  // The browser aborts the transaction after the values were put: the second store fails.
  const put = IDBObjectStore.prototype.put;
  IDBObjectStore.prototype.put = function (...a) {
    const request = put.apply(this, a);
    if (this.name === 'entries') this.transaction.abort();
    return request;
  };
  const [status] = await window.saves(1, 'slot', new Uint8Array(MB).fill(2));
  // A throw between the two puts must not commit the first one.
  IDBObjectStore.prototype.put = function (...a) {
    if (this.name === 'entries') throw new DOMException('broken', 'DataError');
    return put.apply(this, a);
  };
  const [thrown] = await window.saves(1, 'slot', new Uint8Array(MB).fill(3));
  IDBObjectStore.prototype.put = put;
  return [status, thrown, await window.shown('slot')];
}, MB);
check(aborted[0] === 6 && aborted[1] === 6 && aborted[2] === `${MB} x 1`, `an aborted and a thrown write fail and keep the old value (${aborted})`);

// ---- two tabs that write at once ----
const other = await open(context);
await load(other);
const race = (p, byte) =>
  p.evaluate(async ([byte, MB]) => {
    const seen = new Set();
    for (let i = 0; i < 40; i++) {
      // A size of its own for each tab, so that a value and an entry of two writes would differ.
      const write = window.saves(1, 'shared', new Uint8Array(byte * MB).fill(byte));
      const [status] = await write;
      if (status !== 200) return [`write ${status}`];
      seen.add(await window.shown('shared'));
    }
    return [...seen];
  }, [byte, MB]);
const [one, two] = await Promise.all([race(page, 1), race(other, 2)]);
const whole = [`${MB} x 1`, `${2 * MB} x 2`];
check([...one, ...two].every((v) => whole.includes(v)), `two tabs that write at once: every read is one whole value (${[...new Set([...one, ...two])]})`);
check(one.includes(whole[1]) || two.includes(whole[0]), 'and the writes of the two tabs did overlap');
const after = await page.evaluate(async () => [await window.shown('shared'), (await window.saves(3, ''))[1].split('\n').find((l) => l.startsWith('shared\t'))]);
check(after[1].split('\t')[1] === after[0].split(' ')[0], `the size in the list is the size of the value (${after})`);
await other.close();

// ---- a tab that closes or crashes during a write ----
const OLD = `${MB} x 7`;
const NEW = `${30 * MB} x 8`;
async function breakOff(how, delay) {
  await page.evaluate(async (MB) => window.saves(1, 'slot', new Uint8Array(MB).fill(7)), MB);
  const victim = await open(context);
  await load(victim);
  await victim.evaluate((MB) => {
    window.saves(1, 'slot', new Uint8Array(30 * MB).fill(8));
  }, MB);
  await victim.waitForTimeout(delay);
  if (how === 'crash') {
    const session = await context.newCDPSession(victim);
    session.send('Page.crash').catch(() => {});
    await page.waitForTimeout(100);
  }
  await victim.close();
  const seen = await page.evaluate(async () => [await window.shown('slot'), (await window.saves(3, ''))[1].split('\n').find((l) => l.startsWith('slot\t'))]);
  return { value: seen[0], fits: seen[1].split('\t')[1] === seen[0].split(' ')[0] };
}
for (const how of ['close', 'crash']) {
  const seen = [];
  for (const delay of [0, 5, 15, 40, 100, 250]) seen.push(await breakOff(how, delay));
  check(seen.every((s) => (s.value === OLD || s.value === NEW) && s.fits), `a tab that ${how === 'crash' ? 'crashes' : 'closes'} during a write leaves the old or the new value (${seen.map((s) => (s.value === OLD ? 'old' : s.value === NEW ? 'new' : s.value))})`);
}

// ---- a browser that is killed ----
await page.evaluate(async (MB) => window.saves(1, 'answered', new Uint8Array(MB).fill(9)), MB);
await page.evaluate((MB) => {
  window.saves(1, 'slot', new Uint8Array(60 * MB).fill(8));
}, MB);
const closed = new Promise((r) => context.on('close', r));
(await context.newCDPSession(page)).send('Browser.crash').catch(() => {});
await closed;
context = await launch(profile);
page = await open(context);
await load(page);
const survived = await page.evaluate(async () => [await window.shown('answered'), await window.shown('slot')]);
check(survived[0] === `${MB} x 9`, `an answered write survives a killed browser (${survived[0]})`);
check([NEW.replace('30', '60'), OLD, `${60 * MB} x 8`].includes(survived[1]) || /^\d+ x [78]$/.test(survived[1]), `and an unanswered one leaves a whole value (${survived[1]})`);
await context.close();

// ---- a full quota ----
// In a profile of its own. In one with many earlier writes, Chromium let writes pass the quota.
const quotaDir = path.join(work, 'quota');
rmSync(quotaDir, { recursive: true, force: true });
const limited = await launch(quotaDir);
const tight = await open(limited);
await load(tight);
// The browser compresses what it stores, so the values over the quota are random bytes.
await tight.evaluate(() => {
  window.random = (size) => {
    const bytes = new Uint8Array(size);
    for (let i = 0; i < size; i += 65536) crypto.getRandomValues(bytes.subarray(i, i + 65536));
    return bytes;
  };
});
const cdp = await limited.newCDPSession(tight);
await cdp.send('Storage.overrideQuotaForOrigin', { origin: new URL(url).origin, quotaSize: 40 * MB });
const full = await tight.evaluate(async (MB) => {
  await window.saves(1, 'slot', new Uint8Array(MB).fill(4));
  const [status] = await window.saves(1, 'slot', window.random(60 * MB));
  const [fresh] = await window.saves(1, 'huge', window.random(60 * MB));
  const [, list] = await window.saves(3, '');
  const [small] = await window.saves(1, 'small', new Uint8Array(10));
  return { status, fresh, kept: await window.shown('slot'), huge: await window.shown('huge'), listed: list.split('\n').find((l) => l.startsWith('slot\t')), small };
}, MB);
check(full.status === 8 && full.fresh === 8, `a write over the quota answers Quota (${full.status} ${full.fresh})`);
check(full.kept === `${MB} x 4` && full.huge === 'status 7' && full.listed.startsWith(`slot\t${MB}\t`), `and changes nothing (${full.kept}, ${full.huge}, ${full.listed})`);
check(full.small === 200, 'a write that fits still works after it');
await limited.close();
rmSync(quotaDir, { recursive: true, force: true });
const empty = await launch(quotaDir);
const appPage = await open(empty);
await (await empty.newCDPSession(appPage)).send('Storage.overrideQuotaForOrigin', { origin: new URL(url).origin, quotaSize: 1 });
const quota = await app(appPage, 'Write', 'slot', 'q', `${10 * MB}`);
check(quota === 'quota', `the app sees Err(Quota) (${quota})`);
await empty.close();

// ---- storage that is not there ----
const browser = await chromium.launch({ env: browserEnv() });
for (const [what, script] of [
  ['no indexedDB', () => Object.defineProperty(window, 'indexedDB', { value: undefined })],
  ['an open that throws SecurityError', () => (IDBFactory.prototype.open = () => { throw new DOMException('denied', 'SecurityError'); })],
  // Firefox private windows before version 115.
  ['an open that fails with InvalidStateError', () => (IDBFactory.prototype.open = () => {
    const request = {};
    setTimeout(() => ((request.error = new DOMException('private', 'InvalidStateError')), request.onerror()));
    return request;
  })],
]) {
  const c = await browser.newContext();
  await c.addInitScript(script);
  const p = await open(c);
  check((await app(p, 'Write', 'slot', 'x')) === 'unsupported' && (await app(p, 'Read', 'slot')) === 'unsupported' && (await app(p, 'List')) === 'unsupported', `${what}: Unsupported`);
  await c.close();
}
// A page that the browser gives no storage: a sandboxed one has an opaque origin, where
// Chromium itself refuses IndexedDB, as it does with site data blocked.
const sandbox = await browser.newPage();
await sandbox.goto(`${url}sandboxed`);
const refused = await sandbox.evaluate(async (url) => {
  const { saves } = await import(`${url}saves.js`);
  const handler = saves(null, '/app.wasm:');
  const out = [];
  for (const num of [0, 1, 2, 3]) out.push(await handler(159, num, `${num === 3 ? '' : 'slot'}\tboink:core.Saves`, new Uint8Array()));
  return out.map(([status, text]) => `${status} ${text}`);
}, url);
check(refused.every((r) => r.startsWith('3 core.Saves: the browser gives no storage: ')), `a sandboxed page: every call answers Unsupported (${refused[0]})`);
await sandbox.close();

// A private window: storage works and ends with the window.
let privateWindow = await browser.newContext();
let p = await open(privateWindow);
check((await app(p, 'Write', 'slot', 'x')) === 'written' && (await app(p, 'Read', 'slot')) === 'read x', 'a private window saves and reads');
await privateWindow.close();
privateWindow = await browser.newContext();
p = await open(privateWindow);
check((await app(p, 'Read', 'slot')) === 'missing', 'and the next one has nothing of it');
// A free kind must not act: 1 is the number of a write.
const freeKind = await p.evaluate(async () => {
  const handler = (await import('/saves.js')).saves(null, '/app.wasm:');
  return [(await handler(160, 1, 'free\tboink:core.Saves', new Uint8Array(1)))[0], (await handler(159, 0, 'free\tboink:core.Saves'))[0]].join();
});
check(freeKind === '3,7', `a free kind answers 3 and writes nothing (${freeKind})`);
await browser.close();

check(errors.length === 0, `no page errors (${errors.join('; ')})`);
server.close();
process.exit(fails ? 1 : 0);
