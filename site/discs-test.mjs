// The stored places of the discs in a browser: node discs-test.mjs [port], after a build (www/site.js).
// It needs Playwright of scripts/fetch-tools.sh, so build.mjs does not run it. It starts serve.mjs
// itself.
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const require = createRequire(new URL('../tools/playwright/', import.meta.url));
let playwright;
try {
  playwright = require('playwright');
} catch {
  playwright = require('playwright-core');
}

const port = process.argv[2] ?? '8794';
const site = `http://127.0.0.1:${port}/roc-boink`;
const server = spawn(process.execPath, [fileURLToPath(new URL('serve.mjs', import.meta.url)), port], { stdio: ['ignore', 'pipe', 'inherit'] });
process.on('exit', () => server.kill());
await new Promise((done) => server.stdout.once('data', done));
const browser = await playwright.chromium.launch({ executablePath: process.env.CHROMIUM });

let faults = 0;
let cases = 0;
const equal = (name, got, wanted) => {
  cases++;
  if (JSON.stringify(got) === JSON.stringify(wanted)) return;
  faults++;
  console.error(`discs-test: ${name}\n  wanted ${JSON.stringify(wanted)}\n  got    ${JSON.stringify(got)}`);
};

const wide = { viewport: { width: 1280, height: 800 } };
const narrow = { viewport: { width: 390, height: 844 }, hasTouch: true };

// The centres of the two grips, in percent of the poster.
const look = (page) =>
  page.evaluate(() => {
    const poster = document.getElementById('poster').getBoundingClientRect();
    return [1, 2].map((n) => {
      const g = document.querySelector(`.grip-${n}`).getBoundingClientRect();
      return [Math.round(((g.x + g.width / 2 - poster.x) / poster.width) * 100), Math.round(((g.y + g.height / 2 - poster.y) / poster.height) * 100)];
    });
  });
const entry = (page) => page.evaluate(() => JSON.parse(localStorage.getItem('boink-discs')));
const rounded = (places) => places && Object.fromEntries(Object.entries(places).map(([k, v]) => [k, v.map(Math.round)]));
const writes = (page) => page.evaluate(() => window.writes);
const ready = (page) => page.waitForFunction(() => window.app?.onPort);
const open = async (page, path = '/docs/boink/model') => {
  await page.goto(`${site}${path}`);
  await ready(page);
};
// A point of the poster, in percent of it.
const point = async (page, x, y) => {
  const r = await page.locator('#poster').boundingBox();
  return [r.x + (r.width * x) / 100, r.y + (r.height * y) / 100];
};
const centre = async (page, n) => {
  const r = await page.locator(`.grip-${n}`).boundingBox();
  return [r.x + r.width / 2, r.y + r.height / 2];
};
const drag = async (page, n, x, y, during) => {
  await page.mouse.move(...(await centre(page, n)));
  await page.mouse.down();
  await page.mouse.move(...(await point(page, x, y)), { steps: 8 });
  await during?.();
  await page.mouse.up();
};
const count = () => {
  window.writes = 0;
  for (const name of ['setItem', 'removeItem']) {
    const own = Storage.prototype[name];
    Storage.prototype[name] = function (key, ...rest) {
      if (key === 'boink-discs') window.writes++;
      return own.call(this, key, ...rest);
    };
  }
};

async function on(options, steps, before) {
  const context = await browser.newContext(options);
  await context.addInitScript(count);
  await before?.(context);
  const page = await context.newPage();
  page.on('pageerror', (e) => equal('no error of a script', String(e), ''));
  page.on('console', (m) => ['error', 'warning'].includes(m.type()) && equal('a clean console', m.text(), ''));
  await steps(page);
  await context.close();
}

try {
  for (const options of [wide, narrow]) {
    const at = `${options.viewport.width}px`;
    await on(options, async (page) => {
      await open(page);
      const rest = await look(page);
      await page.mouse.click(...(await centre(page, 1)));
      equal(`${at}: a press that moves nothing writes nothing`, [await writes(page), await entry(page)], [0, null]);
      await page.waitForTimeout(600);
      await drag(page, 1, 20, 40, async () => equal(`${at}: no write during a drag`, await writes(page), 0));
      equal(`${at}: one write at its end`, [await writes(page), rounded(await entry(page))], [1, { one: [20, 40] }]);
      equal(`${at}: the disc is there, the second where it was`, await look(page), [[20, 40], rest[1]]);
      await page.reload();
      await ready(page);
      equal(`${at}: after a reload`, [await look(page), await writes(page)], [[[20, 40], rest[1]], 0]);
      await drag(page, 2, 80, 30);
      equal(`${at}: the second disc too`, [await writes(page), rounded(await entry(page)), await look(page)], [1, { one: [20, 40], two: [80, 30] }, [[20, 40], [80, 30]]]);
      await page.evaluate(() => document.querySelector('a[href="/roc-boink/docs/boink/handlers"]').click());
      await page.waitForTimeout(300);
      equal(`${at}: on another page`, await look(page), [[20, 40], [80, 30]]);
      await drag(page, 1, 140, -40);
      equal(`${at}: a drag past the edge stops there`, rounded(await entry(page)).one, [100, 0]);
      await page.setViewportSize({ width: options.viewport.width === 390 ? 1280 : 390, height: 800 });
      await page.waitForTimeout(300);
      equal(`${at}: at the other width`, await look(page), [[100, 0], [80, 30]]);
      await open(page);
      equal(`${at}: and after a load there`, await look(page), [[100, 0], [80, 30]]);
      await page.setViewportSize(options.viewport);
      await page.waitForTimeout(700);
      await page.mouse.dblclick(...(await point(page, 45, 50)));
      await page.waitForTimeout(100);
      equal(`${at}: a double click removes the entry`, [await entry(page), await look(page)], [null, rest]);
      await page.reload();
      await ready(page);
      equal(`${at}: and the discs stay at rest`, await look(page), rest);
    });
  }

  // A touch that the browser takes away leaves the disc where it was, and that is stored once.
  await on(narrow, async (page) => {
    await open(page);
    await page.evaluate(async () => {
      const grip = document.querySelector('.grip-1');
      const r = document.getElementById('poster').getBoundingClientRect();
      const send = (type, x) => grip.dispatchEvent(new PointerEvent(type, { bubbles: true, pointerId: 7, pointerType: 'touch', button: 0, clientX: r.x + x, clientY: r.y + 60 }));
      send('pointerdown', 200);
      send('pointermove', 100);
      send('pointercancel', 100);
      send('lostpointercapture', 100);
    });
    equal('a cancelled drag: one write', [await writes(page), Object.keys((await entry(page)) ?? {})], [1, ['one']]);
  });

  // What is not a place counts as none; a place outside is brought in.
  for (const [name, value] of [['broken', '{'], ['an old form', '[[1,2],[3,4]]'], ['not finite', '{"one":[null,1e999]}'], ['text', '{"one":["5","5"]}'], ['null', 'null']]) {
    await on(wide, async (page) => {
      await open(page);
      const got = await look(page);
      await page.evaluate(() => localStorage.clear());
      await open(page);
      equal(`a stored value: ${name}`, got, await look(page));
    }, (context) => context.addInitScript((value) => !sessionStorage.getItem('set') && (sessionStorage.setItem('set', '1'), localStorage.setItem('boink-discs', value)), value));
  }
  await on(wide, async (page) => {
    await open(page);
    equal('a place outside the poster', (await look(page))[0], [100, 0]);
  }, (context) => context.addInitScript(() => localStorage.setItem('boink-discs', '{"one":[900,-3]}')));

  // The stored place is that of the first frame.
  for (const options of [wide, narrow]) {
    await on(options, async (page) => {
      await open(page);
      await page.waitForTimeout(500);
      equal(`the first frame, ${options.viewport.width}px`, await page.evaluate(() => window.first), '25% 35%');
    }, (context) => context.addInitScript(() => {
      localStorage.setItem('boink-discs', '{"one":[25,35]}');
      requestAnimationFrame(function look() {
        const stage = document.querySelector('.stage');
        const style = stage && getComputedStyle(stage);
        if (style?.getPropertyValue('--x1')) window.first = `${style.getPropertyValue('--x1').trim()} ${style.getPropertyValue('--y1').trim()}`;
        else requestAnimationFrame(look);
      });
    }));
  }

  // Storage that throws: the discs move, and keep their places from page to page.
  await on(wide, async (page) => {
    await open(page);
    await drag(page, 1, 20, 40);
    await page.evaluate(() => document.querySelector('a[href="/roc-boink/docs/boink/handlers"]').click());
    await page.waitForTimeout(300);
    equal('blocked storage', (await look(page))[0], [20, 40]);
  }, (context) => context.addInitScript(() => Object.defineProperty(window, 'localStorage', { get: () => { throw new Error('blocked'); } })));

  await on({ ...wide, javaScriptEnabled: false }, async (page) => {
    await page.goto(`${site}/docs/boink/model`);
    equal('no JavaScript: at rest', (await look(page))[0], [53, 64]);
  });
} finally {
  await browser.close();
  server.kill();
}
console.log(`discs-test: ${cases} cases, ${faults} faults`);
process.exit(faults ? 1 : 0);
