// The platforms of the docs in a browser: node platform-test.mjs [port], after a build. A page of a
// platform chooses it, and a page for each platform shows the chosen one (www/site.js). The name of the
// platform over the list of pages opens the Docs menu (PlatformButton.boink). It needs
// Playwright of scripts/fetch-tools.sh, so build.mjs does not run it. It starts serve.mjs itself.
import { spawn } from 'node:child_process';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { docsPages, pagesOn, platformNames, platformsOf } from './nav.mjs';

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
const names = Object.fromEntries(platformNames());
// The titles of the list of a platform, in order.
const titles = (slug) => pagesOn(slug).map((p) => p.title);

// What a reader sees of the platform. Only what is displayed counts.
const look = (page) =>
  page.evaluate(() => {
    const seen = (e) => e.checkVisibility();
    const text = (selector) => [...document.querySelectorAll(selector)].filter(seen).map((e) => e.textContent.trim());
    // What the platform shows of the list of pages, also while the panel is closed (below 800px).
    const isListed = (e) => {
      for (let at = e; at.id !== 'pages'; at = at.parentElement) if (getComputedStyle(at).display === 'none') return false;
      return true;
    };
    const listed = (selector) => [...document.querySelectorAll(selector)].filter(isListed).map((e) => e.textContent.trim());
    const heading = (h) => {
      const parts = [...h.querySelectorAll('[data-for]')];
      return (parts.length ? parts.filter(isListed) : [h]).map((e) => e.textContent.trim()).join(' ');
    };
    const link = (word) => text('nav[aria-label="Previous and next page"] a').find((t) => t.startsWith(word))?.slice(word.length) ?? '';
    return {
      url: location.pathname.slice('/roc-boink'.length) || '/',
      chosen: document.documentElement.dataset.platform ?? '',
      headings: [...document.querySelectorAll('#pages h2')].map(heading),
      sections: listed('#pages h3'),
      titles: listed('#pages li'),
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
        equal(`${at}: a page of the platform`, [own.chosen, own.crumb, shown.headings, own.current, own.marked, await stored(page)], [slug, name, [name], [slug], [slug], slug]);
        equal(`${at}: its list`, shown.titles, titles(slug));
        await follow(page, '/docs/boink/model');
        const shared = await look(page);
        equal(`${at}: a shared page after it`, [shared.url, shared.chosen, shared.crumb, shared.headings, shared.current, shared.marked, shared.page], ['/docs/boink/model', slug, name, [name], [slug], [slug], ['The model']]);
        equal(`${at}: the list of a shared page`, [shared.titles, shared.sections], [titles(slug), shown.sections]);
        if (options === narrow) equal(`${at}: the title of the panel`, (await page.getByRole('button', { name: /All pages on/ }).innerText()).split('\n')[0], `All pages on ${name}`);
        await page.reload();
        await ready(page);
        const again = await look(page);
        equal(`${at}: reload`, [again.chosen, again.crumb, again.headings, again.current], [slug, name, [name], [slug]]);
        await page.goBack();
        await ready(page);
        await settle(page);
        equal(`${at}: back`, [(await look(page)).url, (await look(page)).chosen], [`/docs/${slug}/getting-started`, slug]);
        await page.goForward();
        await ready(page);
        await settle(page);
        equal(`${at}: forward`, [(await look(page)).url, (await look(page)).chosen, (await look(page)).crumb], ['/docs/boink/model', slug, name]);

        // A page of the platform stands between shared ones.
        await open(page, '/');
        const turn = (word) => page.locator('nav[aria-label="Previous and next page"] div a:visible', { hasText: word });
        equal(`${at}: the first page has a next one only`, [await turn('Previous').count(), await turn('Next').count()], [0, 1]);
        await turn('Next').click();
        await settle(page);
        const next = await look(page);
        equal(`${at}: next of the overview`, [next.url, next.chosen, next.previous], [`/docs/${slug}/getting-started`, slug, 'Overview']);
        await turn('Previous').click();
        await settle(page);
        equal(`${at}: and back`, [(await look(page)).url, (await look(page)).chosen], ['/', slug]);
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

  await on(wide, async (page) => {
    await open(page, '/docs/web/getting-started');
    equal('the sections of the web', (await look(page)).sections, ['Introduction', 'Model and handlers', 'Template syntax', 'App', 'Styling', 'Special elements', 'Runtime', 'Server', 'System', 'Ship', 'Misc', 'Reference']);
  });

  // ---- shared pages that a platform does not have ----

  const notes = (page) => page.evaluate(() => [...document.querySelectorAll('main p')].filter((p) => p.checkVisibility() && /^Not available on/.test(p.textContent)).map((p) => p.textContent));
  const excluded = docsPages().filter((p) => p.group === 'boink' && platformsOf(p.id).length < 5);
  equal('some pages are not for each platform', excluded.length > 0, true);
  for (const viewport of [wide, narrow]) {
    await on(viewport, async (page) => {
      const at = `${viewport.viewport.width}px`;
      await open(page, '/docs/macos/getting-started');
      await open(page, '/docs/boink/boink-frame');
      const shown = await look(page);
      equal(`${at}: a page that MacOS does not have`, [shown.chosen, shown.headings, shown.titles, shown.page, shown.previous, shown.next, shown.crumb], ['macos', ['MacOS'], titles('macos'), [], '', '', 'MacOS']);
      equal(`${at}: it says so`, await notes(page), ['Not available on MacOS.']);
      equal(`${at}: and has its text`, await page.locator('article').innerText().then((t) => t.length > 500), true);
      // In the app, with no load of the page.
      await follow(page, '/docs/blitz/getting-started');
      await follow(page, '/docs/boink/model');
      await page.evaluate(() => { const a = document.createElement('a'); a.href = '/roc-boink/docs/boink/boink-frame'; document.querySelector('main').append(a); a.click(); a.remove(); });
      await settle(page);
      const has = await look(page);
      equal(`${at}: Blitz has it`, [has.url, has.page, has.previous, has.next, await notes(page)], ['/docs/boink/boink-frame', ['<boink:frame>'], '<boink:every>', '<boink:media>', []]);
    });
  }
  // The neighbors go over the gap: MacOS has no `<boink:frame>` between these two.
  await on(wide, async (page) => {
    await open(page, '/docs/macos/getting-started');
    await open(page, '/docs/boink/boink-every');
    equal('next of a page before a gap', (await look(page)).next, '<boink:media>');
    await open(page, '/docs/boink/boink-media');
    equal('previous of a page after a gap', (await look(page)).previous, '<boink:every>');
    await open(page, '/docs/boink/style');
    equal('two pages in a row that MacOS does not have', [(await look(page)).previous, (await look(page)).next, await notes(page)], ['', '', ['Not available on MacOS.']]);
  });
  await on({ ...wide, javaScriptEnabled: false }, async (page) => {
    await page.goto(`${site}/docs/boink/boink-frame`);
    const shown = await look(page);
    equal('no JavaScript: such a page is that of the web', [shown.headings, shown.titles, shown.page, shown.next, await notes(page)], [['Web'], titles('web'), ['<boink:frame>'], '<boink:media>', []]);
  });

  // ---- the name of the platform over the list ----

  const name = '#platform-button';
  // Whether the Docs menu is open, with what its two buttons say, and the place of the focus.
  const menu = async (page) => {
    await page.waitForTimeout(500);
    return page.evaluate(() => ({
      open: document.querySelector('#docs-menu').checkVisibility({ visibilityProperty: true }),
      expanded: ['#docs-button', '#platform-button'].map((b) => document.querySelector(b).ariaExpanded),
      focus: document.activeElement.closest('#docs-menu') ? 'menu' : document.activeElement.id,
    }));
  };
  const shut = (focus = '') => ({ open: false, expanded: ['false', 'false'], focus });
  const shown = (focus = '') => ({ open: true, expanded: ['true', 'true'], focus });
  const away = (page) => page.mouse.move(700, 790);
  // The first row of the menu is in the window, with nothing over it.
  const reachable = (page) =>
    page.locator('#docs-menu a').first().evaluate((a) => {
      const r = a.getBoundingClientRect();
      return r.top >= 0 && r.bottom <= innerHeight && a.contains(document.elementFromPoint(r.left + 5, r.top + r.height / 2));
    });

  for (const path of ['/docs/blitz/getting-started', '/docs/boink/model']) {
    await on(wide, async (page) => {
      await open(page, path);
      const label = path === '/docs/boink/model' ? 'Web' : 'Blitz';
      equal(`${path}: the name is a heading with a button`, [await page.getByRole('heading', { level: 2, name: label, exact: true }).getByRole('button', { name: label, exact: true }).count(), await page.locator('[id="docs-menu"]').count()], [1, 1]);
      await page.hover(name);
      equal(`${path}: hover opens`, await menu(page), shown());
      equal(`${path}: the name stays over the menu`, await page.evaluate((name) => {
        const r = document.querySelector(name).getBoundingClientRect();
        return !!document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2).closest(name);
      }, name), true);
      await page.locator('#docs-menu a').nth(2).hover({ force: true });
      equal(`${path}: open on the way to a row`, await menu(page), shown());
      await away(page);
      equal(`${path}: leaving closes`, await menu(page), shut());
      await page.hover(name);
      await away(page);
      equal(`${path}: a pointer that crosses the name opens nothing`, await menu(page), shut());

      await page.hover(name);
      await menu(page);
      await page.click(name);
      equal(`${path}: the first click after a hover keeps it open`, await menu(page), shown('platform-button'));
      await page.click(name);
      equal(`${path}: the second closes, and the pointer on the name does not open it again`, await menu(page), shut('platform-button'));
      await away(page);
      await page.hover(name);
      await menu(page);
      await page.keyboard.press('Escape');
      equal(`${path}: Escape closes and gives the focus to the name`, await menu(page), shut('platform-button'));
      await away(page);

      for (const key of ['Enter', 'Space']) {
        await page.focus(name);
        await page.keyboard.press(key);
        equal(`${path}: ${key} opens and goes to the rows`, await menu(page), shown('menu'));
        await page.keyboard.press('Escape');
        equal(`${path}: Escape after ${key}`, await menu(page), shut('platform-button'));
      }
      await page.focus('#docs-button');
      await page.keyboard.press('Enter');
      equal(`${path}: the button of the header leaves the focus`, await menu(page), shown('docs-button'));
      await page.keyboard.press('Escape');
      equal(`${path}: and gets it back`, await menu(page), shut('docs-button'));

      await page.focus(name);
      await page.keyboard.press('Enter');
      await menu(page);
      await page.keyboard.press('Tab');
      await page.keyboard.press('Tab');
      await page.keyboard.press('Enter');
      await settle(page);
      equal(`${path}: a row with the keyboard`, [(await look(page)).url, (await menu(page)).open], ['/docs/dvui/getting-started', false]);
    });
  }

  // The name is in view, and the header is not.
  await on(wide, async (page) => {
    await open(page, '/docs/dvui/getting-started');
    await page.evaluate(() => scrollTo(0, 90));
    await page.hover(name);
    equal('scrolled: hover opens a menu in view', [await menu(page), await reachable(page)], [shown(), true]);
    await away(page);
    equal('scrolled: leaving closes', await menu(page), shut());
  });

  await on(wide, async (page) => {
    await open(page, '/docs/dvui/getting-started');
    await page.click('#search-wide');
    await page.keyboard.type('each');
    await settle(page);
    // The list lies over the name, as a menu does: only the keyboard reaches it.
    await page.focus(name);
    await page.keyboard.press('Enter');
    equal('the menu closes the list of the search', [await menu(page), await page.locator('#search-list').isVisible()], [shown('menu'), false]);
  });

  for (const scrolled of [0, 200]) {
    await on(narrow, async (page) => {
      await open(page, '/docs/macos/getting-started');
      await page.getByRole('button', { name: /All pages on/ }).click();
      await page.evaluate((y) => scrollTo(0, y), scrolled);
      // A mouse on a narrow window: the menu would come over the name, with a row under the pointer.
      await page.hover(name);
      equal(`phone, ${scrolled}px: hover opens nothing`, await menu(page), shut(''));
      await page.tap(name);
      equal(`phone, ${scrolled}px: a tap opens a menu in view`, [await menu(page), await reachable(page)], [shown('menu'), true]);
      await page.locator('#docs-menu a').nth(1).tap();
      await settle(page);
      equal(`phone, ${scrolled}px: a row`, [(await look(page)).url, (await menu(page)).open], ['/docs/blitz/getting-started', false]);
    });
  }

  await on({ ...wide, javaScriptEnabled: false }, async (page) => {
    await page.goto(`${site}/docs/dvui/layout`);
    await page.focus(name);
    equal('no JavaScript: the focus on the name shows the menu', await page.locator('#docs-menu').waitFor({ state: 'visible', timeout: 5000 }).then(() => true, () => false), true);
  });

  // ---- the addresses that moved ----

  for (const [choice, from, to] of [
    [null, 'boink/getting-started#install', 'web/getting-started#install'],
    ['dvui', 'boink/getting-started#install', 'dvui/getting-started#install'],
    ['mobile', 'boink/dev-mode', 'mobile/dev-mode'],
    ['macos', 'boink/css', 'web/css'],
    ['amiga', 'boink/dev-mode', 'web/dev-mode'],
    ['blitz', 'boink/boink-key', 'dvui/keys'],
  ]) {
    await on(wide, async (page) => {
      await page.goto(`${site}/docs/${from}`);
      await page.waitForURL(`${site}/docs/${to}`, { timeout: 5000 }).catch(() => {});
      equal(`${from} for ${choice}`, page.url().slice(site.length), `/docs/${to}`);
    }, (context) => context.addInitScript((choice) => choice && !localStorage.getItem('boink-platform') && localStorage.setItem('boink-platform', choice), choice));
  }
  await on({ ...wide, javaScriptEnabled: false }, async (page) => {
    await page.goto(`${site}/docs/boink/dev-mode`);
    await page.waitForURL(`${site}/docs/web/dev-mode`, { timeout: 5000 }).catch(() => {});
    equal('no JavaScript: an old address', page.url().slice(site.length), '/docs/web/dev-mode');
  });

  // A link of a shared page to a page that each platform has.
  await on(wide, async (page) => {
    await open(page, '/docs/mobile/getting-started');
    await follow(page, '/docs/boink/editors');
    await page.locator('article a:visible', { hasText: 'Getting started' }).click();
    await settle(page);
    equal('a link to the page of the chosen platform', (await look(page)).url, '/docs/mobile/getting-started');
  });

  // Two tabs: a page does not change by itself, and a new load takes the last choice.
  await on(wide, async (first, context) => {
    await open(first, '/docs/web/getting-started');
    const second = await context.newPage();
    await open(second, '/docs/dvui/getting-started');
    await settle(first);
    equal('the first tab stays', [(await look(first)).chosen, (await look(first)).crumb], ['web', 'Web']);
    await follow(first, '/docs/boink/model');
    equal('its shared page too', [(await look(first)).chosen, (await look(first)).crumb, (await look(first)).headings], ['web', 'Web', ['Web']]);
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
    equal('an unknown value is none', [(await look(page)).chosen, (await look(page)).crumb, (await look(page)).headings], ['', 'Web', ['Web']]);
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
      equal(`no JavaScript: web, ${options.viewport.width}px`, [shared.headings, shared.titles, shared.crumb, shared.current, shared.next !== ''], [['Web'], titles('web'), 'Web', ['web'], true]);
      await page.goto(`${site}/docs/dvui/layout`);
      const own = await look(page);
      equal(`no JavaScript: a page of a platform, ${options.viewport.width}px`, [own.headings, own.titles, own.crumb], [['DVUI'], titles('dvui'), 'DVUI']);
    });
  }
} finally {
  await browser.close();
  server.kill();
}
console.log(`platform-test: ${cases} cases, ${faults} faults`);
process.exit(faults ? 1 : 0);
