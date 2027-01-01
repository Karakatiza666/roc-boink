// The title of every page at many widths: node poster-test.mjs [port], after a build. It needs
// Playwright of scripts/fetch-tools.sh, so build.mjs does not run it. It starts serve.mjs itself.
// No word may come near the right edge of the window, or stand on a line that the poster cuts
// (a descender may be cut: the title stands on the lower edge). With SIZES=1 it prints the sizes.
// In the list of the pages of the docs, the title of the current page is on one line inside its bar,
// nothing covers its end, and from 800px its row is as high as when the page is not current. From
// 1024px the bar also ends at the poster's edge, and each title of the list is on one line.
import { spawn } from 'node:child_process';
import { readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { redirectFiles } from './redirects.mjs';

const require = createRequire(new URL('../tools/playwright/', import.meta.url));
let playwright;
try {
  playwright = require('playwright');
} catch {
  playwright = require('playwright-core');
}

const widths = [320, 390, 600, ...Array.from({ length: 15 }, (_, i) => 800 + 80 * i)];
// From this width the titles of the list of pages must fit (Sidebar.boink).
const fitFrom = 1024;
widths.push(fitFrom);
widths.sort((a, b) => a - b);
const margin = 2;
const pages = readdirSync(new URL('dist/', import.meta.url), { recursive: true })
  .filter((f) => f.endsWith('.html') && !f.startsWith('_boink') && !f.endsWith('index.html') && !redirectFiles.includes(f))
  .map((f) => (f === '404.html' ? 'no/such/page' : f.slice(0, -5)));

const port = process.argv[2] ?? '8792';
const server = spawn(process.execPath, [fileURLToPath(new URL('serve.mjs', import.meta.url)), port], { stdio: ['ignore', 'pipe', 'inherit'] });
await new Promise((done) => server.stdout.once('data', done));
process.on('exit', () => server.kill());
const browser = await playwright.chromium.launch({ executablePath: process.env.CHROMIUM });
const page = await browser.newPage();

const measure = () => {
  const h1 = document.querySelector('#poster h1');
  const size = parseFloat(getComputedStyle(h1).fontSize);
  // The last letter's ink passes its box by the negative letter spacing.
  const spacing = -parseFloat(getComputedStyle(h1).letterSpacing) || 0;
  let right = 0;
  for (const word of h1.querySelectorAll('span')) {
    const range = document.createRange();
    range.selectNodeContents(word);
    for (const r of range.getClientRects()) right = Math.max(right, r.right + spacing);
  }
  // The bottom of an empty inline box is on the baseline.
  const baseline = (word, side) => {
    const probe = document.createElement('i');
    probe.style.display = 'inline-block';
    // The probe must not wrap to a line of its own.
    word.style.whiteSpace = 'nowrap';
    word[side](probe);
    const y = probe.getBoundingClientRect().bottom;
    probe.remove();
    word.style.whiteSpace = '';
    return y;
  };
  const poster = document.getElementById('poster').getBoundingClientRect();
  const words = h1.querySelectorAll('span');
  return {
    title: h1.textContent.trim(),
    size: Math.round(size * 10) / 10,
    past: Math.round(right - document.documentElement.clientWidth),
    below: Math.round(baseline(words[words.length - 1], 'append') - poster.bottom),
    // The first line, up to the height of its capitals.
    above: Math.round(poster.top - (baseline(words[0], 'prepend') - 0.72 * size)),
  };
};

// The current page in the list of pages (Sidebar.boink), if the page has one.
const measureCurrent = () => {
  const list = document.getElementById('pages');
  // Below 800px the list is closed until its button opens it.
  list?.classList.replace('hidden', 'block');
  const link = [...(list?.querySelectorAll('a[aria-current="page"]') ?? [])].find((a) => a.checkVisibility());
  if (!link) return null;
  const range = document.createRange();
  range.selectNodeContents(link);
  const [text, ...more] = range.getClientRects();
  const bar = link.getBoundingClientRect();
  link.scrollIntoView({ block: 'center' });
  const seen = range.getBoundingClientRect();
  const covered = document.elementFromPoint(Math.min(seen.right, innerWidth) - 1, seen.top + seen.height / 2) !== link;
  scrollTo(0, 0);
  // Compare with the row of a page that is not current and has the same title. Below 800px the list
  // has two columns and the current row crosses both, so the heights differ by design.
  let jump = 0;
  if (getComputedStyle(link.closest('ul')).columnCount === '1') {
    const row = link.parentElement;
    const plain = [...list.querySelectorAll('li > a:not([aria-current])')].find((a) => a.checkVisibility()).parentElement.cloneNode(true);
    plain.firstElementChild.textContent = link.textContent;
    const height = row.getBoundingClientRect().height;
    row.replaceWith(plain);
    jump = height - plain.getBoundingClientRect().height;
    plain.replaceWith(row);
  }
  const wrapped = [...list.querySelectorAll('li > a, li:not(:has(> a))')].filter((item) => {
    if (!item.checkVisibility()) return false;
    const r = document.createRange();
    r.selectNodeContents(item);
    return r.getClientRects().length > 1;
  });
  return {
    lines: 1 + more.length,
    past: Math.ceil(text.right - bar.right),
    covered,
    jump,
    beyondPoster: Math.round(bar.right - document.getElementById('poster').getBoundingClientRect().left),
    wrapped: wrapped.map((item) => item.textContent),
  };
};

// The largest empty space between the parts of a page of the docs: the poster, the document, and the
// links to the previous and the next page. From 800px the list of pages is beside them and must not
// push them apart; below that it is one of the parts.
const maxGap = 40;
const measureGap = () => {
  const list = document.getElementById('pages');
  if (!list) return 0;
  const parts = [...list.parentElement.children].filter((e) => e !== list || innerWidth < 800).map((e) => e.getBoundingClientRect()).filter((r) => r.height > 0);
  return Math.max(...parts.slice(1).map((r, i) => Math.round(r.top - parts[i].bottom)));
};

let faults = 0;
for (const url of pages) {
  await page.goto(`http://127.0.0.1:${port}/roc-boink/${url}`);
  await page.evaluate(() => document.fonts.ready);
  for (const width of widths) {
    await page.setViewportSize({ width, height: 800 });
    const m = await page.evaluate(measure);
    if (process.env.SIZES) console.log(JSON.stringify([url, m.title, width, m.size]));
    if (m.past > -margin || m.below > 0 || m.above > 0) {
      faults++;
      console.error(`poster-test: ${url} "${m.title}" at ${width}: right edge ${m.past}px, baseline ${m.below}px below, top ${m.above}px above`);
    }
    const gap = await page.evaluate(measureGap);
    if (gap > maxGap) {
      faults++;
      console.error(`poster-test: ${url} at ${width}: ${gap}px of empty space between two parts of the page`);
    }
    const c = await page.evaluate(measureCurrent);
    if (c && (c.lines > 1 || c.past > 0 || c.covered || c.jump)) {
      faults++;
      console.error(`poster-test: ${url} current page in the list at ${width}: ${c.lines} lines, ${c.past}px past its bar, covered: ${c.covered}, row ${c.jump}px higher`);
    }
    if (c && width >= fitFrom && (c.beyondPoster > 0 || c.wrapped.length)) {
      faults++;
      const found = [c.beyondPoster > 0 && `the bar of "${m.title}" passes the poster's edge by ${c.beyondPoster}px`, c.wrapped.length && `two lines in the list: "${c.wrapped.join('", "')}"`].filter(Boolean);
      console.error(`poster-test: ${url} at ${width}: ${found.join('; ')}. Give the page a shorter title in Nav.roc.`);
    }
  }
}
await browser.close();
console.log(`poster-test: ${pages.length} pages at ${widths.length} widths, ${faults} faults`);
process.exit(faults ? 1 : 0);
