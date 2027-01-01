// The browser and device APIs of the web platform in headless Chromium, on the site of
// examples/web_apis: node web_apis.mjs <case|all> <the site of the check build> <port> [<the site of
// the release build>, on the next port]. Run by scripts/web-apis.sh. Exit 1 on a failed check.
//
// A case is a function of `cases` below. `open(options)` gives a page of the app in a new browser
// context (options: `permissions`, `init` a script that runs before the page's own, `release` for
// the release build); `is` checks
// until a probe gives the value. An error on the console that a case did not take fails it.
import http from 'node:http';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [wanted, dist, port, releaseDist] = process.argv.slice(2);
const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.css': 'text/css' };
// The bodies that the app sent to POST /upload.
const uploads = [];
// A WAV file: `seconds` of a 440 Hz tone, 16-bit mono at 8000 Hz.
function wav(seconds) {
  const rate = 8000;
  const n = Math.round(seconds * rate);
  const b = Buffer.alloc(44 + n * 2);
  b.write('RIFF', 0);
  b.writeUInt32LE(36 + n * 2, 4);
  b.write('WAVEfmt ', 8);
  b.writeUInt32LE(16, 16);
  b.writeUInt16LE(1, 20);
  b.writeUInt16LE(1, 22);
  b.writeUInt32LE(rate, 24);
  b.writeUInt32LE(rate * 2, 28);
  b.writeUInt16LE(2, 32);
  b.writeUInt16LE(16, 34);
  b.write('data', 36);
  b.writeUInt32LE(n * 2, 40);
  for (let i = 0; i < n; i++) b.writeInt16LE(Math.round(16000 * Math.sin((2 * Math.PI * 440 * i) / rate)), 44 + i * 2);
  return b;
}
// The sound of the playback case (examples/web_apis plays /tone.wav).
const tone = wav(5);
const serve = (dir) => http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname;
  if (req.method === 'POST' && p === '/upload') {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      uploads.push(Buffer.concat(chunks));
      res.writeHead(200, { 'content-type': 'text/plain' }).end(`got ${uploads.at(-1).length} bytes`);
    });
    return;
  }
  if (p === '/tone.wav') return res.writeHead(200, { 'content-type': 'audio/wav' }).end(tone);
  const file = path.join(dir, p === '/' ? 'index.html' : p);
  try {
    const body = readFileSync(file);
    res.writeHead(200, { 'content-type': mime[path.extname(file)] ?? 'text/plain' }).end(body);
  } catch {
    res.writeHead(404).end();
  }
});
const servers = [];
async function listen(dir, port) {
  const server = serve(dir);
  servers.push(server);
  await new Promise((done) => server.listen(port, '127.0.0.1', done));
  return `http://127.0.0.1:${port}`;
}
const origin = await listen(dist, Number(port));
const releaseOrigin = releaseDist && (await listen(releaseDist, Number(port) + 1));
const browser = await chromium.launch({ env: browserEnv(), args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] });

let fails = 0;
let name = '';
const contexts = [];
const errors = [];

async function open({ permissions = [], init, release, url } = {}) {
  const context = await browser.newContext({ permissions });
  contexts.push(context);
  if (init) await context.addInitScript(init);
  const page = await context.newPage();
  page.on('pageerror', (e) => errors.push(`page: ${e.message}`));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  await page.goto(url ?? (release ? releaseOrigin : origin));
  // `load` can come before the first view, and a key before it reaches no subscription.
  await page.waitForSelector('#app > *', { state: 'attached' });
  return page;
}

async function is(what, probe, want) {
  let got;
  for (let i = 0; i < 400; i++) {
    try {
      got = await probe();
    } catch (e) {
      got = e.message;
    }
    if (JSON.stringify(got) === JSON.stringify(want)) return console.log(`PASS ${name}: ${what}`);
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL ${name}: ${what}\n  got  ${JSON.stringify(got)}\n  want ${JSON.stringify(want)}`);
}

const text = (page, selector) => () => page.locator(selector).textContent();
const hex = (alg, bytes) => createHash(alg).update(bytes).digest('hex');
// 100 bytes that differ, so a wrong range gives a wrong hash and a wrong body.
const fixture = Buffer.from(Array.from({ length: 100 }, (_, i) => (i * 7) % 256));
const pick = (page) => page.setInputFiles('#file', { name: 'fixture.bin', mimeType: 'application/octet-stream', buffer: fixture });

const cases = {
  // tests/spec/not_here.roc: an app with no media add-on. A desktop kind (189) has no add-on
  // on the web, a media kind (179) has one that the page did not get, and a last (245) and a
  // file (39) kind are unknown. Each answers 3 (`NotHere`) with no error on the console.
  async 'not-here'() {
    const page = await open({ url: await listen(process.env.NOT_HERE, Number(port) + 2) });
    await page.click('button');
    await is('each kind with no service answers 3', text(page, '#answers'), '189:3 179:3 245:3 39:3 241:3');
  },

  // tests/spec/tape_media.roc: no add-on takes the kinds of another one. The recorder of core `Tape`
  // leaves `Media.finish!` to media.js, and the kinds of TCP and SQLite answer 3 with region.js loaded.
  async kinds() {
    const page = await open({ url: await listen(process.env.KINDS, Number(port) + 3), permissions: ['camera', 'microphone'] });
    await page.click('#record');
    await is('a page with the recorder finishes a recording', text(page, '#clip-out'), 'a clip with bytes');
    await page.click('#tape');
    await is('and takes its tape', text(page, '#tape-out'), 'a tape');
    await page.click('#others');
    await is('TCP and SQLite are not here, with the add-on region loaded', text(page, '#others-out'), '2:30 PM, 3 not on the web, 3 not on the web');
  },

  async print() {
    // The dialog of a real `print()` is not in headless Chromium: count the calls.
    const page = await open({ init: () => ((window.printCalls = 0), (window.print = () => window.printCalls++)) });
    await page.click('#print-page');
    await is('a task prints the page, and gets no PDF', text(page, '#printed'), 'printed, no PDF here');
    await is('with one call of window.print()', () => page.evaluate(() => window.printCalls), 1);
  },

  async clipboard() {
    const granted = await open({ permissions: ['clipboard-read', 'clipboard-write'] });
    const onClipboard = () => granted.evaluate(() => navigator.clipboard.readText());
    await granted.click('#copy');
    await is('a handler writes the clipboard', onClipboard, 'from a handler');
    await granted.evaluate(() => navigator.clipboard.writeText('set by the test'));
    await granted.click('#paste');
    await is('a handler reads the clipboard', text(granted, '#pasted'), 'text: set by the test');
    await granted.click('#task-copy');
    await is('a task writes the clipboard', onClipboard, 'from a task');
    await is('and gets Ok', text(granted, '#copied'), 'copied');
    await granted.click('#task-paste');
    await is('a task reads the clipboard', text(granted, '#pasted'), 'text: from a task');
    await granted.evaluate(() => navigator.clipboard.writeText(''));
    await granted.click('#paste');
    await is('an empty clipboard is Empty', text(granted, '#pasted'), 'empty');

    const refused = await open();
    await refused.click('#paste');
    await is('a read with no permission is Denied', text(refused, '#pasted'), 'denied');

    const none = await open({ init: () => Object.defineProperty(navigator, 'clipboard', { value: undefined }) });
    const why = 'the clipboard needs https or localhost';
    await none.click('#task-paste');
    await is('a page with no clipboard is NotHere', text(none, '#pasted'), `not here: ${why}`);
    await none.click('#task-copy');
    await is('for a write too', text(none, '#copied'), `not here: ${why}`);
    await none.click('#copy');
    await is('a failed copy from a handler goes to the console', () => errors.splice(0), [`boink: clipboard: ${why}`]);

    const locked = await open({ init: () => (navigator.clipboard.writeText = () => Promise.reject(new DOMException('no', 'NotAllowedError'))) });
    await locked.click('#task-copy');
    await is('a refused write is Denied', text(locked, '#copied'), 'denied');
    await locked.click('#copy');
    await is('and from a handler goes to the console', () => errors.splice(0), ['boink: clipboard: the write was refused']);
  },

  async random() {
    const page = await open();
    await page.click('#random-ctx');
    await page.click('#random-task');
    const is32 = (selector) => async () => /^[0-9a-f]{64}$/.test(await text(page, selector)());
    await is('a handler gets 32 bytes', is32('#from-ctx'), true);
    await is('a task gets 32 bytes', is32('#first'), true);
    await is('each time new ones', async () => new Set(await Promise.all(['#from-ctx', '#first', '#second'].map((s) => text(page, s)()))).size, 3);
    await is('a UUID is version 4', async () => /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(await text(page, '#uuid')()), true);
    await is('65536 bytes are the most, one more gives none', text(page, '#over'), '65536 0');
  },

  async announce() {
    const page = await open();
    const said = () => page.locator('[aria-live]').evaluateAll((els) => els.map((el) => `${el.getAttribute('aria-live')}: ${el.textContent}`));
    await page.click('#announce-task');
    await is('each mode has its live region, with the message', said, ['polite: Saved', 'assertive: Failed']);
    await is('the region takes no room on the page', () => page.locator('[aria-live]').first().evaluate((el) => [el.offsetWidth, getComputedStyle(el).position]), [1, 'fixed']);
    await page.evaluate(() => {
      window.changes = [];
      const see = (list) => list.forEach((m) => window.changes.push(m.target.textContent));
      new MutationObserver(see).observe(document.querySelector('[aria-live=polite]'), { childList: true });
    });
    await page.click('#announce-task');
    await is('the same message again is a new change', () => page.evaluate(() => window.changes), ['', 'Saved']);
    await is('and the regions are reused', () => page.locator('[aria-live]').count(), 2);
  },

  async digest() {
    const page = await open();
    await pick(page);
    await is('the file is picked', text(page, '#picked'), '1');
    await page.click('#digest-ctx');
    await is('a handler hashes bytes 10 to 29', text(page, '#ctx-range'), hex('sha256', fixture.subarray(10, 30)));
    await page.click('#digest-task');
    await is('a task hashes bytes 10 to 29', text(page, '#range'), hex('sha256', fixture.subarray(10, 30)));
    await is('and the whole file', text(page, '#whole'), hex('sha256', fixture));
    await page.click('#hmac');
    await is('HMAC-SHA-256, RFC 4231 case 1', text(page, '#mac1'), 'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7');
    await is('HMAC-SHA-256, RFC 4231 case 2', text(page, '#mac2'), '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843');
  },

  async shortcut() {
    const page = await open();
    // Runs after the app's listener on `document`: whether the key's default was prevented.
    await page.evaluate(() => addEventListener('keydown', (e) => (window.prevented = e.defaultPrevented)));
    const heard = async () => (await text(page, '#shortcuts')()).trim();
    const prevented = () => page.evaluate(() => window.prevented);
    const key = (init) => page.evaluate((init) => void document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { bubbles: true, cancelable: true, ...init })), init);
    let want = [];
    const fires = async (what, press, shortcut) => {
      await press();
      want.push(shortcut);
      await is(what, heard, want.join(' '));
    };
    // A shortcut that fires after it, so the one before had its turn.
    const nothing = async (what, press) => {
      await press();
      await fires(what, () => page.keyboard.press('Control+KeyJ'), 'mod+j');
    };
    await fires('Control+K is mod+k off Apple', () => page.keyboard.press('Control+KeyK'), 'mod+k');
    await is('and its default is prevented', prevented, true);
    await nothing('Shift+Control+K is not mod+k', () => page.keyboard.press('Shift+Control+KeyK'));
    await nothing('nor is Alt+Control+K', () => page.keyboard.press('Alt+Control+KeyK'));
    await page.keyboard.down('Control');
    await fires('a press of mod+k', () => page.keyboard.down('KeyK'), 'mod+k');
    await page.keyboard.down('KeyK');
    await is('a repeat is prevented too', prevented, true);
    await page.keyboard.up('KeyK');
    await fires('and does not fire: mod+j is next', () => page.keyboard.down('KeyJ'), 'mod+j');
    await fires('with `repeat` a repeat fires', () => page.keyboard.down('KeyJ'), 'mod+j');
    await page.keyboard.up('KeyJ');
    await page.keyboard.up('Control');
    await fires('mod+minus on a German layout is the key at Minus', () => key({ key: 'ß', code: 'Minus', ctrlKey: true }), 'mod+minus');
    await nothing('and not the key that types a minus there', () => key({ key: '-', code: 'Slash', ctrlKey: true }));
    await fires('a Cyrillic layout gives the US letter', () => key({ key: 'л', code: 'KeyK', ctrlKey: true }), 'mod+k');
    await fires('Shift+Slash is shift+slash', () => page.keyboard.press('Shift+Slash'), 'shift+slash');
    await fires('Alt+PageDown', () => page.keyboard.press('Alt+PageDown'), 'alt+page_down');
    await fires('k alone', () => page.keyboard.press('KeyK'), 'k');
    await page.focus('#box');
    await fires('k with a checkbox focused', () => page.keyboard.press('KeyK'), 'k');
    for (const field of ['#typing', '#editable']) {
      await page.focus(field);
      await nothing(`k does not fire in ${field}`, () => page.keyboard.press('KeyK'));
      await nothing(`nor does shift+slash in ${field}`, () => page.keyboard.press('Shift+Slash'));
      await fires(`mod+k does in ${field}`, () => page.keyboard.press('Control+KeyK'), 'mod+k');
    }
    await is('a k in a field is typed', () => page.inputValue('#typing'), 'k?');
    await fires('mod+u while its block is there', () => page.keyboard.press('Control+KeyU'), 'mod+u');
    await page.click('#drop-extra');
    await nothing('and not after', () => page.keyboard.press('Control+KeyU'));

    const mac = await open({ init: () => Object.defineProperty(navigator, 'userAgentData', { value: { platform: 'macOS' } }) });
    await mac.keyboard.press('Control+KeyK');
    await mac.keyboard.press('Meta+KeyK');
    await mac.keyboard.press('Control+KeyJ');
    await mac.keyboard.press('Meta+KeyJ');
    await is('on Apple mod is Command', async () => (await text(mac, '#shortcuts')()).trim(), 'mod+k mod+j');
  },

  async keydown() {
    const page = await open();
    await page.keyboard.down('Shift');
    await page.keyboard.down('KeyA');
    await is('a key has key, code and mods', text(page, '#key-down'), 'A KeyA shift');
    await page.keyboard.down('KeyA');
    await is('and repeat', text(page, '#key-down'), 'A KeyA shift repeat');
    await page.keyboard.up('KeyA');
    await is('keyup too', text(page, '#key-up'), 'A KeyA shift');
    await page.keyboard.up('Shift');
    await page.keyboard.press('Control+KeyB');
    await is('Control is primary off Apple', text(page, '#key-down'), 'b KeyB primary');
    // A key of an input method's composition reaches no subscription.
    await page.evaluate(() => document.body.dispatchEvent(new KeyboardEvent('keydown', { key: 'q', code: 'KeyQ', isComposing: true, bubbles: true })));
    await page.keyboard.press('Enter');
    await is('then Enter', text(page, '#key-down'), 'Enter Enter');
  },

  async outside() {
    const page = await open();
    const menus = () => page.locator('#menu').count();
    const count = text(page, '#menu-outside');
    const opened = async () => {
      await page.click('#open-menu');
      await is('the menu is open', menus, 1);
    };
    await opened();
    await page.click('#item');
    await is('a press inside keeps the menu', async () => [await menus(), await count()], [1, '0']);
    await page.click('#elsewhere');
    await is('a press outside closes it', count, '1');
    await page.dispatchEvent('#elsewhere', 'pointerdown');
    await is('a leaving element gets no event', async () => [await menus(), await count()], [1, '1']);
    await is('the menu goes', menus, 0);
    await opened();
    // The banner leaves: a press on it does nothing. `click()` presses nothing, so the menu stays.
    await page.evaluate(() => document.querySelector('#drop-banner').click());
    await page.dispatchEvent('#banner', 'pointerdown');
    await is('a press in a leaving block does nothing', async () => [await page.locator('#banner').count(), await count()], [1, '1']);
    await page.dispatchEvent('#elsewhere', 'pointerdown');
    await is('one elsewhere does', count, '2');
    const links = text(page, '#link-outside');
    const before = Number(await links());
    await page.click('#link');
    await page.click('#elsewhere');
    await is('a click|outside runs for a click elsewhere only', links, String(before + 1));
  },

  async 'window-path'() {
    const page = await open();
    const logged = [];
    page.on('console', (m) => logged.push(m.text()));
    await page.evaluate(() => postMessage({ text: 'from a message' }, '*'));
    await is('`on|data.text` reads the message', text(page, '#message'), 'from a message');
    await page.click('#elsewhere');
    await is('`on|target.id` reads the click', text(page, '#target-id'), 'elsewhere');
    await page.evaluate(() => postMessage({ other: 1 }, '*'));
    await is('a value that does not decode is logged', () => logged.length > 0, true);
    await is('and runs no handler', text(page, '#message'), 'from a message');
  },

  async status() {
    const page = await open();
    const facts = () => Promise.all(['#online', '#visible', '#focused'].map((s) => text(page, s)()));
    await is('the values at mount', facts, ['online', 'visible', 'focused']);
    await page.context().setOffline(true);
    await is('offline', text(page, '#online'), 'offline');
    await page.context().setOffline(false);
    await is('online again', text(page, '#online'), 'online');
    await page.evaluate(() => {
      Object.defineProperty(document, 'visibilityState', { value: 'hidden', configurable: true });
      document.dispatchEvent(new Event('visibilitychange'));
      document.hasFocus = () => false;
      dispatchEvent(new Event('blur'));
    });
    await is('hidden and blurred', facts, ['online', 'hidden', 'blurred']);
    await page.evaluate(() => {
      delete document.visibilityState;
      document.dispatchEvent(new Event('visibilitychange'));
      delete document.hasFocus;
      dispatchEvent(new Event('focus'));
    });
    await is('and back', facts, ['online', 'visible', 'focused']);
  },

  async match() {
    const page = await open();
    await is('wide at mount', text(page, '#wide'), 'wide');
    await page.setViewportSize({ width: 600, height: 600 });
    await is('under 40rem', text(page, '#wide'), 'narrow');
    await page.setViewportSize({ width: 640, height: 600 });
    await is('40rem', text(page, '#wide'), 'wide');
  },

  async region() {
    // The browser's first language is the region.
    const page = await open({ init: "window.lang = 'en-US'; Object.defineProperty(navigator, 'language', { get: () => window.lang });" });
    await is('the formats at mount', text(page, '#formats'), 'en_US 1,234.57 May 3, 2028 2:05 PM');
    await page.click('#ask-region');
    await is('a task reads them', text(page, '#asked-region'), 'en_US 1,234,567');
    await page.evaluate(() => ((window.lang = 'de-DE'), dispatchEvent(new Event('languagechange'))));
    await is('a change of the language', text(page, '#formats'), 'de_DE 1.234,57 03.05.2028 14:05');
    await page.click('#ask-region');
    await is('and a task reads them', text(page, '#asked-region'), 'de_DE 1.234.567');
  },

  async paste() {
    const page = await open();
    const got = text(page, '#paste-got');
    // A paste of `items` (a text, or files as [name, type, content]) on `selector`, as the
    // browser makes it. A chromium test cannot fill the system clipboard with files.
    const paste = (items, selector = 'body') =>
      page.evaluate(
        ([items, selector]) => {
          const data = new DataTransfer();
          for (const item of items) {
            if (typeof item === 'string') data.setData('text/plain', item);
            else data.items.add(new File([item[2]], item[0], { type: item[1] }));
          }
          document.querySelector(selector).dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
        },
        [items, selector],
      );
    await is('the app loads', text(page, '#paste-read'), 'Read');
    // The first paste can come before paste.js is there.
    await is('a text', async () => (await paste(['two\nlines']), await got()), 'text two\nlines');
    await paste([['a.txt', 'text/plain', 'abc'], ['b.bin', '', '12345']]);
    await is('files, with no refused', got, 'files a.txt:text/plain:3 b.bin::5');
    await page.click('#paste-read');
    await is('a pasted file is a picked file', text(page, '#paste-text'), 'abc');
    await paste([['image.png', 'image/png', 'png']]);
    await is('a picture of the clipboard', got, 'files Pasted picture.png:image/png:3');
    await paste(['cells', ['image.png', 'image/png', 'png']]);
    await is('a text wins over the picture of it', got, 'text cells');
    await paste(['x'.repeat((1 << 20) + 1)]);
    await is('a text over 1 MiB', got, 'too large');
    await paste(['in a field'], '#paste-field');
    await paste([], 'body');
    await is('a text field and an empty clipboard are left alone', got, 'too large');
    await paste(['mine'], '#paste-taken');
    await is('onpaste|prevent takes the paste', got, 'the element');
    await page.click('#paste-newer');
    await is('the newest one gets the paste', async () => (await paste(['y']), await got()), 'the newer one');
    await page.click('#paste-newer');
    await is('and the one before it again', async () => (await paste(['z']), await got()), 'text z');
  },

  async 'ports-init'() {
    const page = await open();
    const sent = (name) => () => page.evaluate((name) => document.body.dataset[name], name);
    await is('a value that `init!` sends reaches ports.js', sent('ready'), 'sent by init!');
    await is('the default export runs once, after the mount', text(page, '#greeted'), 'from ports.js, run 1');
    await page.click('#echo');
    await is('a handler sends to ports.js', sent('echo'), 'from a handler');
    await page.click('#double');
    await is('a function export answers a port call', text(page, '#doubled'), '42');
    // The page's own handlers win, also on the instance after a restart.
    await page.evaluate(() => {
      window.app.onPort('echo', (v) => (window.own = v));
      window.app.onPort('ready', (v) => (window.again = v));
    });
    await page.click('#echo');
    await is('`onPort` replaces a handler of ports.js', () => page.evaluate(() => window.own), 'from a handler');
    await page.click('#crash');
    await is('the app restarts and `init!` sends again', () => page.evaluate(() => window.again), 'sent by init!');
    await is('the default export does not run again', text(page, '#greeted'), '');
  },

  async warn() {
    const misses = async (release) => {
      const page = await open({ release });
      const warnings = [];
      page.on('console', (m) => m.type() === 'warning' && m.text().startsWith('boink:') && warnings.push(m.text()));
      for (const button of await page.locator('.misses').all()) {
        await button.click();
        await button.click();
      }
      // The focus moves in a task of its own, after the effects of the clicks before.
      await page.click('#focus-found');
      await is('a selector that matches works', () => page.evaluate(() => document.activeElement.id), 'target');
      return warnings;
    };
    const dev = await misses(false);
    await is('a dev or check build warns once for each call and selector', () => dev, [
      'boink: focus!: no element matches "nowhere"',
      'boink: focus_last!: no element matches ".nowhere"',
      'boink: show_modal!: no element matches ".no-dialog"',
      'boink: show_modal!: not a <dialog>: "#not-dialog"',
      'boink: close_modal!: no element matches ".no-dialog"',
      'boink: scroll_to!: no element matches ".no-list"',
      'boink: scroll_to!: no lazy list in "#not-dialog"',
      'boink: port "nobody" has no handler: add export function nobody to ports.js',
    ]);
    const released = await misses(true);
    await is('a release build prints nothing', () => released, []);
  },

  async 'js-call'() {
    const page = await open();
    await page.click('#js-calls');
    const lines = async () => (await text(page, '#js-calls-out')()).split('\n');
    await is('five outcomes', async () => (await lines()).length, 5);
    const [echo, refused, crashed, wrong, nothing] = await lines();
    await is('an answer decodes', () => echo, 'hi 1,2,3');
    await is('`fx.fail` is the typed failure', () => refused, 'Failed: Refused("no").');
    await is('another throw is Thrown with its message', () => crashed, 'The JavaScript threw: boom');
    await is('an answer of the wrong type is Undecodable with the endpoint', () => wrong.startsWith('The answer does not fit its type: Fx.wrong: '), true);
    await is('`undefined` answers {}', () => nothing, 'empty');
    await is('the JS module loaded once, from _boink/js/fx/ or _boink/fx/', () => page.evaluate(() => performance.getEntriesByType('resource').filter((r) => /\/fx\/Fx\./.test(r.name)).length), 1);
  },

  async 'js-cancel'() {
    const page = await open();
    const log = () => page.evaluate(() => globalThis.fx_log ?? []);
    await page.click('#js-slow');
    await page.click('#js-slow');
    await is('the second call answers', text(page, '#js-slow-out'), 'done 2');
    await is('the restart aborted the signal of the first, and only that', log, ['aborted 1 true']);
  },

  async 'js-handle'() {
    const page = await open();
    const log = () => page.evaluate(() => globalThis.fx_log ?? []);
    await page.click('#js-handle');
    await is('a handle in a nested input is the object', text(page, '#js-handle-out'), '6 7');
    await is('the scope end frees it once', log, ['freed 7']);
    await page.click('#js-gone');
    await is('a use after `free!` is Gone', text(page, '#js-gone-out'), 'The object was freed: Fx.bump: handle 2');
    await is('`free!` freed it, and the scope end did not again', log, ['freed 7', 'freed 0']);
  },

  async 'js-listen'() {
    const page = await open();
    const log = () => page.evaluate(() => globalThis.fx_log ?? []);
    await page.click('#js-listen');
    await is('`next!` reads 3 values, then Ended', text(page, '#js-listen-out'), '1 2 3 ended');
    await is('the end ran the stop function', log, ['stopped 3']);
    await page.click('#js-endless');
    await is('two values of a stream with no end', text(page, '#js-endless-out'), '1 2 ');
    await is('the scope end ran its stop function', log, ['stopped 3', 'stopped 0']);
  },

  async 'js-file'() {
    const page = await open();
    await pick(page);
    await is('the file is picked', text(page, '#picked'), '1');
    await page.click('#js-file');
    await is('`fx.file` reads the picked file; `read_file!` reads a file of `fx.add_file`', text(page, '#js-file-out'), `100 ${fixture.subarray(0, 4).toString('hex')}; made by JS`);
  },

  async 'js-sub'() {
    const page = await open();
    const log = () => page.evaluate(() => globalThis.fx_log ?? []);
    await page.click('#sub-toggle');
    await is('the values reach `on`', text(page, '#sub-value'), 'a');
    await page.click('#sub-rename');
    await is('new arguments give the values of a new stream', text(page, '#sub-value'), 'b');
    await is('after the old stream stopped', log, ['started a', 'stopped a', 'started b']);
    await page.click('#sub-toggle');
    await is('a closed `{#if}` runs the stop function', log, ['started a', 'stopped a', 'started b', 'stopped b']);

    await page.click('#finite');
    // `broken` sends its one value and failure, then a second failure and a value that come too late.
    await is('`onfail` runs once', text(page, '#sub-fails'), 'Failed: Refused("lost").');
    await is('`onend` runs', text(page, '#sub-ends'), 'end');
    await is('the values of both streams, none after the failure', async () => (await text(page, '#sub-values')()).split(' ').sort(), ['', '1', '2', '3', 'b1']);
    await is('a start that throws runs `onfail`', text(page, '#sub-crash'), 'The JavaScript threw: no start');

    // The handle of a value belongs to the block of its tag.
    await is('a value can carry a handle', text(page, '#held-has'), '1');
    await page.click('#held-use');
    await is('which an effect call takes', text(page, '#held-use-out'), '101');
    await page.click('#finite');
    await is('the end of the block frees it', async () => (await log()).filter((l) => l.startsWith('freed')), ['freed 101']);
  },

  async 'js-component-handle'() {
    const page = await open();
    const log = () => page.evaluate(() => globalThis.fx_log ?? []);
    await page.click('#held');
    await is('the component sends a handle', text(page, '#held-has'), '1');
    await page.click('#held-use');
    await is('an effect call gets the object', text(page, '#held-use-out'), '11');
    await page.click('#held');
    await is('`destroy` frees it', log, ['component freed 11']);
    await page.click('#held-use');
    await is('a later call is Gone', text(page, '#held-use-out'), 'The object was freed: Fx.bump: handle 1');
  },

  async size() {
    const page = await open();
    const box = text(page, '#box-size');
    await is('the first size is the border box', box, '112 62');
    await is('width and height of a vertical writing mode', text(page, '#tall-size'), '30 70');
    await page.click('#widen');
    await is('a new width', box, '212 62');
    await page.click('#pad');
    await is('a change of the padding only', box, '222 72');
  },

  async visible() {
    const page = await open();
    const log = text(page, '#seen-log');
    await is('out of view at mount', log, 'out ');
    await page.locator('#seen').scrollIntoViewIfNeeded();
    await is('scrolled into view', log, 'out in ');
    await page.locator('#scroller').evaluate((n) => (n.scrollTop = 0));
    await is('scrolled out of view', log, 'out in out ');
  },

  async unobserve() {
    // The elements that each observer watches now.
    const page = await open({
      init: () => {
        window.observed = {};
        for (const name of ['ResizeObserver', 'IntersectionObserver']) {
          const set = (window.observed[name] = new Set());
          const { observe, unobserve } = window[name].prototype;
          window[name].prototype.observe = function (n, o) {
            if (n.id === 'watched') set.add(n);
            observe.call(this, n, o);
          };
          window[name].prototype.unobserve = function (n) {
            set.delete(n);
            unobserve.call(this, n);
          };
        }
      },
    });
    const log = text(page, '#watched-log');
    const events = async () => (await log()).trim().split(' ').sort();
    const watching = () => page.evaluate(() => [observed.ResizeObserver.size, observed.IntersectionObserver.size]);
    await page.locator('#watched').scrollIntoViewIfNeeded();
    await is('a size and a visibility at mount', events, ['100', 'seen']);
    await is('both observers watch it', watching, [1, 1]);
    const before = await log();
    await page.click('#unwatch');
    // The element stays while its `out:` play runs.
    await page.evaluate(() => (document.querySelector('#watched').style.width = '150px'));
    await page.evaluate(() => new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))));
    await is('a leaving block gets no event', log, before);
    await is('the removed element is not watched', watching, [0, 0]);
    await is('and got no event', log, before);
    await page.click('#rewatch');
    await is('a new element is watched', watching, [1, 1]);
  },

  async capture() {
    const page = await open();
    await page.click('#capture-on');
    const size = text(page, '#cap-size');
    await is('the camera has a size', async () => /^[1-9]\d* [1-9]\d*$/.test(await size()), true);
    await is('the preview shows the capture as its srcObject', () => page.evaluate(() => {
      const v = document.querySelector('#preview');
      return v.srcObject instanceof MediaStream && v.getAttribute('src').startsWith('boink-media:');
    }), true);
    await is('the preview plays', () => page.evaluate(() => document.querySelector('#preview').readyState >= 2), true);
    await is('the level is over 0', async () => Number(await text(page, '#cap-level')()) > 0, true);
    await is('the recording has bytes', async () => Number(await text(page, '#cap-bytes')()) > 0, true);
    await is('the clip of file_url! loads, with the size of the camera', text(page, '#clip-info'), await size());
    await is('and plays', () => page.evaluate(() => document.querySelector('#clip').play().then(() => 'played', (e) => e.message)), 'played');
    await page.evaluate(() => (window.kept = document.querySelector('#preview').srcObject));
    await is('the tracks are live', () => page.evaluate(() => kept.getTracks().map((t) => t.readyState)), ['live', 'live']);
    await page.click('#capture-off');
    await is('closing the {#if} stops the tracks', () => page.evaluate(() => kept.getTracks().map((t) => t.readyState)), ['ended', 'ended']);
    await is('and no problem', text(page, '#cap-problem'), '');
  },

  async photo() {
    const page = await open();
    await page.click('#snap');
    await is('a JPEG of the camera; a microphone has no picture', async () => /^image\/jpeg bytes 0 [1-9]\d*; no photo$/.test(await text(page, '#photo-out')()), true);
    await page.click('#open-mic');
    await is('a closed capture is gone', text(page, '#opened'), 'closed: no device');
    const granted = await open({ permissions: ['camera'] });
    await granted.click('#devices');
    await is('the permission and the devices', text(granted, '#devices-out'), 'granted mic camera');
  },

  async denied() {
    const refused = await open({ init: () => (navigator.mediaDevices.getUserMedia = () => Promise.reject(new DOMException('no', 'NotAllowedError'))) });
    await refused.click('#open-mic');
    await is('a refused capture is Denied', text(refused, '#opened'), 'denied');
    const missing = await open({ init: () => (navigator.mediaDevices.getUserMedia = () => Promise.reject(new DOMException('no', 'NotFoundError'))) });
    await missing.click('#open-mic');
    await is('no device is NoDevice', text(missing, '#opened'), 'no device');
    const none = await open({ init: () => Object.defineProperty(navigator, 'mediaDevices', { value: undefined }) });
    await none.click('#open-mic');
    await is('a page with no media is NotHere', text(none, '#opened'), 'not here: the camera and the microphone need https or localhost');
  },

  async playback() {
    const page = await open();
    const player = (f) => () => page.evaluate(f);
    await is('loadedmetadata gives the duration', text(page, '#duration'), '5');
    await page.click('#play');
    await is('paused false plays', player(() => !document.querySelector('#player').paused), true);
    await is('the element writes that it plays', text(page, '#paused'), 'playing');
    await is('the element writes the time', async () => Number(await text(page, '#time')()) > 0, true);
    await page.click('#seek');
    await is('time 2 seeks', player(() => Math.floor(document.querySelector('#player').currentTime)), 2);
    await page.click('#half');
    await page.click('#mute');
    await page.click('#fast');
    await is('volume, muted and rate', player(() => ((p) => [p.volume, p.muted, p.playbackRate])(document.querySelector('#player'))), [0.5, true, 2]);
    await page.evaluate(() => (document.querySelector('#player').volume = 0.25));
    await is('the element writes its volume', text(page, '#volume'), '0.25');
    await page.evaluate(() => (document.querySelector('#player').muted = false));
    await is('and its muted', text(page, '#muted'), 'sound');
    await page.click('#pause');
    await is('paused true pauses', player(() => document.querySelector('#player').paused), true);
    await is('the element writes that it is paused', text(page, '#paused'), 'paused');

    const refused = await open({ init: () => (HTMLMediaElement.prototype.play = () => Promise.reject(new DOMException('no', 'NotAllowedError'))) });
    await is('the sound loaded', text(refused, '#duration'), '5');
    await refused.click('#play');
    await is('a refused play writes paused back', text(refused, '#paused'), 'paused');
  },

  async waveform() {
    const page = await open();
    await page.setInputFiles('#file', { name: 'tone.wav', mimeType: 'audio/wav', buffer: wav(0.5) });
    await is('the file is picked', text(page, '#picked'), '1');
    await page.click('#peaks');
    await is('200 peaks, the loudest near full', async () => ((t) => t[0] === '200' && Number(t[1]) > 100)((await text(page, '#peaks-out')()).split(' ')), true);
    await pick(page);
    await page.click('#peaks');
    await is('a file that is no audio fails', async () => (await text(page, '#peaks-out')()).startsWith('failed: not audio'), true);
  },

  async sound() {
    const page = await open();
    await page.setInputFiles('#file', { name: 'tone.wav', mimeType: 'audio/wav', buffer: wav(0.3) });
    await is('the file is picked', text(page, '#picked'), '1');
    await page.click('#play-sound');
    await is('a sound plays to its end; a missing one fails', text(page, '#sound-out'), 'ended failed');
    await is('the console has only the 404 of the missing one', () => errors.splice(0).filter((e) => !/404/.test(e)), []);
  },

  async upload() {
    const empty = await open();
    uploads.length = 0;
    await empty.click('#stream');
    await is('a transfer of a part of no file is an error', text(empty, '#answer'), 'The request did not complete (no such file)');
    const request = await open();
    await request.click('#part');
    await is('a request of a part of no file is one too', text(request, '#answer'), 'The request did not complete (no such file)');
    await is('and nothing is sent', () => uploads.length, 0);

    for (const [button, what, want] of [
      ['#part', 'a request', fixture.subarray(10, 30)],
      ['#tail', 'a part past the end', fixture.subarray(90)],
      ['#stream', 'a transfer', fixture.subarray(10, 30)],
    ]) {
      const page = await open();
      await pick(page);
      await is('the file is picked', text(page, '#picked'), '1');
      uploads.length = 0;
      await page.click(button);
      await is(`${what} gets the answer`, text(page, '#answer'), `got ${want.length} bytes`);
      await is(`${what} sends only its bytes`, () => uploads.map((u) => u.toString('hex')), [want.toString('hex')]);
    }
  },
};

const names = wanted === 'all' ? Object.keys(cases) : [wanted];
for (name of names) {
  if (!cases[name]) {
    console.log(`FAIL no case "${name}": ${Object.keys(cases).join(', ')}`);
    fails++;
    break;
  }
  try {
    await cases[name]();
  } catch (e) {
    fails++;
    console.log(`FAIL ${name}: ${e.message}`);
  }
  await is('the console has no error', () => errors, []);
  errors.length = 0;
  for (const context of contexts.splice(0)) await context.close();
}
await browser.close();
for (const server of servers) server.close();
process.exit(fails ? 1 : 0);
