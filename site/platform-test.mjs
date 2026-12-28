// The platforms of the docs in a browser: node platform-test.mjs [port], after a build. A page of a
// platform chooses it, and a page for each platform shows the chosen one (www/site.js). It needs
// Playwright of scripts/fetch-tools.sh, so build.mjs does not run it. It starts serve.mjs itself.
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

const port = process.argv[2] ?? '8793';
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
  console.error(`platform-test: ${name}\n  wanted ${JSON.stringify(wanted)}\n  got    ${JSON.stringify(got)}`);
};

const wide = { viewport: { width: 1280, height: 800 } };
const narrow = { viewport: { width: 390, height: 844 }, hasTouch: true };
const names = { web: 'Web', blitz: 'Blitz', dvui: 'DVUI', macos: 'MacOS', mobile: 'Mobile' };

// What a reader sees of the platform. Only what is displayed counts.
const look = (page) =>
  page.evaluate(() => {
    const seen = (e) => e.checkVisibility();
    const text = (selector) => [...document.querySelectorAll(selector)].filter(seen).map((e) => e.textContent.trim());
    // What the platform shows of the list of pages, also while the panel is closed (below 800px).
    const listed = (selector) => [...document.querySelectorAll(selector)].filter((e) => getComputedStyle(e.closest('[data-for]')).display !== 'none').map((e) => e.textContent.trim());
    const link = (word) => text('nav[aria-label="Previous and next page"] a').find((t) => t.startsWith(word))?.slice(word.length) ?? '';
    return {
      url: location.pathname.slice('/roc-boink'.length) || '/',
      chosen: document.documentElement.dataset.platform ?? '',
      lists: listed('#pages h2'),
      crumb: document.querySelector('.stage p:first-child').innerText,
      previous: link('Previous'),
      next: link('Next'),
      // The rows of the Docs menu that say they are the current one, whether the menu is open or not.
      current: [...document.querySelectorAll('#docs-menu a')].filter((a) => a.getAttribute('aria-current') === 'true' || [...a.querySelectorAll('.sr-only')].some((s) => getComputedStyle(s).display !== 'none')).map((a) => a.getAttribute('href').split('/')[3]),
      marked: [...document.querySelectorAll('#docs-menu a')].filter((a) => getComputedStyle(a).backgroundColor !== 'rgba(0, 0, 0, 0)').map((a) => a.getAttribute('href').split('/')[3]),
      page: listed('#pages a[aria-current="page"]'),
    };
  });
const ready = (page) => page.waitForFunction(() => window.app?.onPort);
const settle = (page) => page.waitForTimeout(300);
const open = async (page, path) => {
  await page.goto(`${site}${path}`);
  await ready(page);
};
// A link of the app, by its path, wherever it stands.
const follow = async (page, path) => {
  await page.evaluate((path) => document.querySelector(`#pages a[href="/roc-boink${path}"]`).click(), path);
  await settle(page);
};
const stored = (page) => page.evaluate(() => localStorage.getItem('boink-platform'));

async function on(options, steps, before) {
  const context = await browser.newContext(options);
  await before?.(context);
  const page = await context.newPage();
  const watch = (p) => {
    p.on('pageerror', (e) => equal('no error of a script', String(e), ''));
    p.on('console', (m) => ['error', 'warning'].includes(m.type()) && !/404|Failed to load resource/.test(m.text()) && equal('a clean console', m.text(), ''));
  };
  context.on('page', watch);
  watch(page);
  await steps(page, context);
  await context.close();
}

try {
  for (const options of [wide, narrow]) {
    for (const [slug, name] of Object.entries(names)) {
      const at = `${slug} ${options.viewport.width}px`;
      await on(options, async (page) => {
        await open(page, `/docs/${slug}/getting-started`);
        const own = await look(page);
        if (options === narrow) await page.getByRole('button', { name: /All pages on/ }).click();
        const shown = await look(page);
        equal(`${at}: a page of the platform`, [own.chosen, own.crumb, shown.lists, own.current, own.marked, await stored(page)], [slug, name, [name, 'Boink'], [slug], [slug], slug]);
        await follow(page, '/docs/boink/model');
        const shared = await look(page);
        equal(`${at}: a shared page after it`, [shared.url, shared.chosen, shared.crumb, shared.lists, shared.current, shared.marked, shared.page], ['/docs/boink/model', slug, name, [name, 'Boink'], [slug], [slug], ['The model']]);
        if (options === narrow) equal(`${at}: the title of the panel`, (await page.getByRole('button', { name: /All pages on/ }).innerText()).split('\n')[0], `All pages on ${name}`);
        await page.reload();
        await ready(page);
        const again = await look(page);
        equal(`${at}: reload`, [again.chosen, again.crumb, again.lists, again.current], [slug, name, [name, 'Boink'], [slug]]);
        await page.goBack();
        await ready(page);
        await settle(page);
        equal(`${at}: back`, [(await look(page)).url, (await look(page)).chosen], [`/docs/${slug}/getting-started`, slug]);
        await page.goForward();
        await ready(page);
        await settle(page);
        equal(`${at}: forward`, [(await look(page)).url, (await look(page)).chosen, (await look(page)).crumb], ['/docs/boink/model', slug, name]);

        // The seam: the shared list comes after the platform's own.
        await open(page, '/');
        const home = await look(page);
        equal(`${at}: one link to the page before the first shared one`, await page.locator('nav[aria-label="Previous and next page"] div a:visible').count(), 2);
        await page.locator('nav[aria-label="Previous and next page"] div a:visible', { hasText: 'Previous' }).click();
        await settle(page);
        const last = await look(page);
        equal(`${at}: previous of the first shared page`, [last.url.split('/')[2], last.chosen, last.next, last.page], [slug, slug, 'Overview', [home.previous]]);
        await page.locator('nav[aria-label="Previous and next page"] div a:visible', { hasText: 'Next' }).click();
        await settle(page);
        equal(`${at}: next of the last page of the platform`, [(await look(page)).url, (await look(page)).chosen], ['/', slug]);
      });
    }

    // The menu chooses, with the keyboard too.
    await on(options, async (page) => {
      await open(page, '/docs/boink/model');
      const fresh = await look(page);
      equal(`with no choice it is web, ${options.viewport.width}px`, [fresh.chosen, fresh.crumb, fresh.current, fresh.marked, await stored(page)], ['', 'Web', ['web'], ['web'], null]);
      await page.focus('#docs-button');
      await page.keyboard.press('Enter');
      await settle(page);
      const rows = await page.locator('#docs-menu li').allInnerTexts();
      equal('the rows of the menu', rows.map((r) => r.split(/\s/)[0]), Object.values(names));
      for (let i = 0; i < 3; i++) await page.keyboard.press('Tab');
      await page.keyboard.press('Enter');
      await settle(page);
      const chosen = await look(page);
      equal(`a row with the keyboard, ${options.viewport.width}px`, [chosen.chosen, chosen.crumb, await stored(page)], ['dvui', 'DVUI', 'dvui']);
    });
  }

  // Two tabs: a page does not change by itself, and a new load takes the last choice.
  await on(wide, async (first, context) => {
    await open(first, '/docs/web/getting-started');
    const second = await context.newPage();
    await open(second, '/docs/dvui/getting-started');
    await settle(first);
    equal('the first tab stays', [(await look(first)).chosen, (await look(first)).crumb], ['web', 'Web']);
    await follow(first, '/docs/boink/model');
    equal('its shared page too', [(await look(first)).chosen, (await look(first)).crumb, (await look(first)).lists], ['web', 'Web', ['Web', 'Boink']]);
    await open(second, '/docs/boink/model');
    await first.reload();
    await ready(first);
    equal('a reload follows the last choice', [(await look(first)).chosen, (await look(second)).chosen], ['dvui', 'dvui']);
  });

  // Storage that throws, and a value that is none: web.
  const blocked = (context) => context.addInitScript(() => Object.defineProperty(window, 'localStorage', { get: () => { throw new Error('blocked'); } }));
  const unknown = (context) => context.addInitScript(() => localStorage.setItem('boink-platform', 'amiga'));
  await on(wide, async (page) => {
    await open(page, '/docs/dvui/getting-started');
    await follow(page, '/docs/boink/model');
    equal('blocked storage: the tab keeps the choice', [(await look(page)).chosen, (await look(page)).crumb], ['dvui', 'DVUI']);
    await page.reload();
    await ready(page);
    equal('blocked storage: web after a load', [(await look(page)).chosen, (await look(page)).crumb], ['', 'Web']);
  }, blocked);
  await on(wide, async (page) => {
    await open(page, '/docs/boink/model');
    equal('an unknown value is none', [(await look(page)).chosen, (await look(page)).crumb, (await look(page)).lists], ['', 'Web', ['Web', 'Boink']]);
  }, unknown);

  // The first paint has the chosen platform: nothing moves after it.
  for (const options of [wide, narrow]) {
    await on(options, async (page) => {
      await open(page, '/docs/boink/model');
      await page.waitForTimeout(800);
      const [shift, first] = await page.evaluate(() => [window.shift, window.first]);
      equal(`no layout shift, ${options.viewport.width}px`, shift, 0);
      equal(`dvui at the first frame, ${options.viewport.width}px`, first, 'DVUI');
    }, (context) => context.addInitScript(() => {
      localStorage.setItem('boink-platform', 'dvui');
      window.shift = 0;
      new PerformanceObserver((list) => list.getEntries().forEach((e) => (window.shift += e.value))).observe({ type: 'layout-shift', buffered: true });
      requestAnimationFrame(function look() {
        const crumb = [...document.querySelectorAll('.stage p:first-child > span')].find((e) => e.checkVisibility());
        if (crumb) window.first = crumb.textContent;
        else requestAnimationFrame(look);
      });
    }));
  }

  // A result of the search chooses its platform.
  await on(wide, async (page) => {
    await open(page, '/docs/web/getting-started');
    await page.click('#search-wide');
    await page.keyboard.type('dvui layout');
    await page.waitForSelector('#search-hit-0');
    await page.keyboard.press('Enter');
    await settle(page);
    equal('a result of another platform', [(await look(page)).url.split('#')[0], (await look(page)).chosen], ['/docs/dvui/layout', 'dvui']);
  });

  // The two addresses with no page.
  for (const path of ['/docs', '/docs/', '/docs/boink']) {
    await on(wide, async (page) => {
      await page.goto(`${site}${path}`);
      await page.waitForURL(`${site}/`);
      await ready(page);
      equal(`${path} goes to the overview`, (await look(page)).url, '/');
    });
  }

  for (const options of [wide, narrow]) {
    await on({ ...options, javaScriptEnabled: false }, async (page) => {
      await page.goto(`${site}/docs/boink/model`);
      const shared = await look(page);
      equal(`no JavaScript: web, ${options.viewport.width}px`, [shared.lists, shared.crumb, shared.current, shared.next !== ''], [['Web', 'Boink'], 'Web', ['web'], true]);
      await page.goto(`${site}/docs/dvui/layout`);
      const own = await look(page);
      equal(`no JavaScript: a page of a platform, ${options.viewport.width}px`, [own.lists, own.crumb], [['DVUI', 'Boink'], 'DVUI']);
    });
  }
} finally {
  await browser.close();
  server.kill();
}
console.log(`platform-test: ${cases} cases, ${faults} faults`);
process.exit(faults ? 1 : 0);
