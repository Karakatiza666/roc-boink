// The title of every page at many widths: node poster-test.mjs [port], after a build. It needs
// Playwright of scripts/fetch-tools.sh, so build.mjs does not run it. It starts serve.mjs itself.
// No word may come near the right edge of the window, or stand on a line that the poster cuts
// (a descender may be cut: the title stands on the lower edge). With SIZES=1 it prints the sizes.
import { spawn } from 'node:child_process';
import { readdirSync } from 'node:fs';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const require = createRequire(new URL('../tools/playwright/', import.meta.url));
let playwright;
try {
  playwright = require('playwright');
} catch {
  playwright = require('playwright-core');
}

const widths = [320, 390, 600, ...Array.from({ length: 15 }, (_, i) => 800 + 80 * i)];
const margin = 2;
const pages = readdirSync(new URL('dist/', import.meta.url), { recursive: true })
  .filter((f) => f.endsWith('.html') && !f.startsWith('_boink') && !f.endsWith('index.html'))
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
  }
}
await browser.close();
console.log(`poster-test: ${pages.length} pages at ${widths.length} widths, ${faults} faults`);
process.exit(faults ? 1 : 0);
