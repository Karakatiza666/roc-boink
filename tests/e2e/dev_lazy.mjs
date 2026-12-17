// The lazy `{#each}` on `boink dev` (WN3, docs/TEMPLATES_DESIGN.md 12.1), run by scripts/dev-web.sh:
// node dev_lazy.mjs <lazy url> <lazy dir> <plain url>
// The lazy copy is examples/lazy_tpl with 2,000 rows; the plain copy has the same list as a plain
// `{#each}` of 1,500 rows. Checks:
//   1. the plain each logs the dev warning once, and the lazy app logs none;
//   2. scroll to row 300: it is at the top of the box;
//   3. a markup edit (level 2: no build) keeps row 300 at the top;
//   4. a reload with the model kept (level 3) puts row 300 at the top again.
// Exit 1 on a failed check.
import { readFileSync, writeFileSync } from 'node:fs';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [lazyUrl, lazyDir, plainUrl] = process.argv.slice(2);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};
async function until(probe, ms = 30000) {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 25))) {
    try {
      if (await probe()) return true;
    } catch {}
  }
  return false;
}

const browser = await chromium.launch({ env: browserEnv() });
try {
  const warn = /mounted \d+ rows\. Add lazy/;
  const open = async (url) => {
    const page = await browser.newPage();
    const lines = [];
    page.on('console', (m) => lines.push(m.text()));
    page.on('pageerror', (e) => console.log('pageerror:', e.message));
    await page.goto(url);
    return { page, lines };
  };
  const plain = await open(plainUrl);
  await until(async () => (await plain.page.locator('#list .row').count()) > 0);
  await new Promise((r) => setTimeout(r, 500));
  check(plain.lines.filter((l) => warn.test(l)).length === 1, 'a plain each of 1,500 rows logs the dev warning once');
  await plain.page.close();

  const { page, lines } = await open(lazyUrl);
  await until(async () => (await page.locator('#list .row').count()) > 0);
  check(lines.filter((l) => warn.test(l)).length === 0, 'a lazy each logs no dev warning');
  const top = () => page.evaluate(() => {
    const box = document.querySelector('#list');
    const b = box.getBoundingClientRect().top;
    const row = [...box.querySelectorAll('.row')].find((r) => r.getBoundingClientRect().bottom > b + 0.5);
    return row ? `${row.id} ${Math.round(row.getBoundingClientRect().top - b)}` : null;
  });
  await page.evaluate(() => window.app.lazy(document.querySelector('#list'), 300));
  check(await until(async () => (await top()) === 'r300 0'), 'scrolled to row 300: it is at the top of the box');

  const file = `${lazyDir}/Rows.boink`;
  const buildsBefore = (readFileSync(`${lazyDir}.log`, 'utf8').match(/boink dev: build \d+ ok/g) ?? []).length;
  writeFileSync(file, readFileSync(file, 'utf8').replace('<p id="status">', '<p id="status" class="edited">'));
  check(await until(async () => (await page.locator('#status.edited').count()) === 1), 'a markup edit reaches the page');
  const buildsAfter = (readFileSync(`${lazyDir}.log`, 'utf8').match(/boink dev: build \d+ ok/g) ?? []).length;
  check(buildsAfter === buildsBefore, 'the markup edit ran no build (level 2)');
  check((await top()) === 'r300 0', 'after the markup edit row 300 is still at the top');

  await page.reload();
  check(await until(async () => (await top()) === 'r300 0'), 'after a reload with the model kept row 300 is at the top again');
  await page.close();
} catch (e) {
  console.log(`FAIL ${e.message}`);
  fails++;
} finally {
  await browser.close();
}
console.log(fails ? `${fails} check(s) failed` : 'all checks passed');
process.exit(fails ? 1 : 0);
