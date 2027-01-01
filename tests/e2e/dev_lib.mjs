// `boink dev` on the web and files that are imported by path (docs/design/lib-imports-design.md 5.5),
// run by scripts/dev-web.sh: node dev_lib.mjs <url> <src dir> <terminal log>
// The app is the web template of `boink new`: its root template is lib/components/Counter.boink.
// The test edits files below lib/ while `boink dev` serves the app:
//   1. a markup edit of the root template reaches the page with no build (level 2), and the count
//      stays;
//   2. a handler edit there is a build (level 3), and the count stays;
//   3. an import of a module with no file fails the build; the file that appears starts a build;
//   4. an edit of that module is a build, a deletion fails one, and the file that is back is good;
//   5. a component of lib/ with no import: a missing one that appears, then a markup edit of it
//      (not the root template: a build);
//   6. an `import "file"` of a template of lib/: an edit of the file is a build;
//   7. a module that nothing imports any more: an edit of it starts no build;
//   8. a `.js` component of lib/: its import, then an edit of it.
// Exit 1 on a failed check.
import { readFileSync, unlinkSync, writeFileSync } from 'node:fs';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [url, src, logFile] = process.argv.slice(2);
const STEP_MS = 60000;
let fails = 0;

function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
}

// Poll `probe` (which may throw while the page loads again) until it is true or STEP_MS pass.
async function until(probe) {
  const end = Date.now() + STEP_MS;
  while (Date.now() < end) {
    try {
      if (await probe()) return true;
    } catch {}
    await new Promise((r) => setTimeout(r, 25));
  }
  return false;
}

const counter = `${src}/lib/components/Counter.boink`;
const format = `${src}/lib/functions/Format.roc`;
const badge = `${src}/lib/components/Badge.boink`;
const chart = `${src}/lib/components/Chart.js`;
const note = `${src}/lib/components/note.txt`;

function edit(file, from, to) {
  const text = readFileSync(file, 'utf8');
  if (!text.includes(from)) throw new Error(`${file} has no ${from}`);
  writeFileSync(file, text.replace(from, to));
}

const badgeText = (text) => `<script lang="roc" component>\nProps : {}\n</script>\n\n<em>${text}</em>\n`;

const formatText = (op) => `Format := [].{\n\tshow : I64 -> Str\n\tshow = |n| (n ${op}).to_str()\n}\n`;

const chartText = (word) => `export default (node, { n }) => {\n  node.textContent = '${word} ' + n;\n};\n`;

const log = () => readFileSync(logFile, 'utf8');
const lines = (re) => (log().match(re) ?? []).length;
const good = () => lines(/boink dev: build \d+ ok/g);
const failed = () => lines(/boink dev: build \d+ failed/g);
const markups = () => lines(/boink dev: markup \d+ with no build/g);

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
page.on('pageerror', (e) => console.log('pageerror:', e.message));
const text = (sel) => page.evaluate((s) => document.querySelector(s)?.textContent ?? null, sel);
const overlay = () => text('#boink-dev-overlay');
const shows = (sel, want) => until(async () => (await text(sel)) === want);

// Save, then wait for one more good or failed build and no further one.
async function build(save, of, what) {
  const before = of();
  save();
  check(await until(async () => of() === before + 1), what);
}

try {
  await page.goto(url);
  check(await shows('.counter b', '0'), 'the app of boink new shows its counter');
  for (let i = 0; i < 3; i++) await page.click('.inc');
  check(await shows('.counter b', '3'), 'three clicks count to 3');

  let builds = good();
  const marks = markups();
  const t0 = Date.now();
  edit(counter, '<b>{count}</b>', '<b class="n">{count}</b>');
  check(await shows('.counter b.n', '3'), 'a markup edit of lib/components/Counter.boink reaches the page, the count stays');
  console.log(`      ${Date.now() - t0} ms from save to page`);
  check(markups() === marks + 1 && good() === builds, 'with no build (level 2)');

  await build(() => edit(counter, 'count = count + 1', 'count = count + 10'), good, 'a handler edit there is a build');
  check(await shows('.counter b.n', '3'), 'the count stays over the build');
  await page.click('.inc');
  check(await shows('.counter b.n', '13'), 'the new handler runs');

  await build(() => {
    edit(counter, 'import core.Ctx\n', 'import core.Ctx\nimport /lib/functions/Format\n');
    edit(counter, '<b class="n">{count}</b>', '<b class="n">{count}</b><i>{Format.show(count)}</i>');
  }, failed, 'an import with no file fails the build');
  check(await until(async () => (await overlay())?.includes('IMPORT NOT FOUND')), 'the page shows IMPORT NOT FOUND');
  await build(() => writeFileSync(format, formatText('* 2')), good, 'the file that appears starts a build');
  check(await shows('.counter i', '26'), 'the page has the new module, the count stays');

  await build(() => writeFileSync(format, formatText('* 100')), good, 'an edit of the module is a build');
  check(await shows('.counter i', '1300'), 'the page has the new text of the module');
  await build(() => unlinkSync(format), failed, 'a deletion of the module starts a build that fails');
  await build(() => writeFileSync(format, formatText('* 3')), good, 'the module that is back starts a good build');
  check(await shows('.counter i', '39'), 'the count stays over the failed build');

  await build(() => edit(counter, '</i>', '</i><Badge />'), failed, 'a tag of lib/ with no file fails the build');
  await build(() => writeFileSync(badge, badgeText('new')), good, 'the component that appears starts a build');
  check(await shows('.counter em', 'new'), 'the page has the component');
  builds = good();
  await build(() => writeFileSync(badge, badgeText('edited')), good, 'a markup edit of a component that is not the root is a build');
  check(await shows('.counter em', 'edited'), 'the page has the edited component');

  writeFileSync(note, 'first');
  await build(() => {
    edit(counter, 'import core.Ctx\n', 'import core.Ctx\nimport "note.txt" as note : Str\n');
    edit(counter, '<Badge />', '<Badge /><u>{note}</u>');
  }, good, 'an `import "file"` of the root template builds');
  check(await shows('.counter u', 'first'), 'the page has the text of the file');
  await build(() => writeFileSync(note, 'second'), good, 'an edit of the file is a build');
  check(await shows('.counter u', 'second'), 'the page has the new text');

  await build(() => {
    edit(counter, 'import /lib/functions/Format\n', '');
    edit(counter, '<i>{Format.show(count)}</i>', '');
  }, good, 'the import of the module goes away');
  builds = good();
  const fails0 = failed();
  writeFileSync(format, formatText('* 7'));
  await new Promise((r) => setTimeout(r, 3000));
  check(good() === builds && failed() === fails0, 'a module that nothing imports starts no build');
  check(await shows('.counter b.n', '13'), 'the count is still 13');

  writeFileSync(chart, chartText('chart'));
  await build(() => {
    edit(counter, 'import core.Ctx\n', 'import core.Ctx\nimport /lib/components/Chart\n');
    edit(counter, '<Badge />', '<Badge /><Chart n={count} />');
  }, good, 'the import of a .js component of lib/ builds');
  check(await shows('.counter boink-js', 'chart 13'), 'the page runs the component');
  await build(() => writeFileSync(chart, chartText('drawing')), good, 'an edit of the .js file is a build');
  check(await shows('.counter boink-js', 'drawing 13'), 'the page runs the new text, the count stays');
} catch (e) {
  check(false, String(e.stack ?? e));
}
await browser.close();
process.exit(fails ? 1 : 0);
