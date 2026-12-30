// The components of `.js` files (docs/TEMPLATES_DESIGN.md "JavaScript components") in headless Chromium:
// node js_component.mjs <example|cases> <a site directory, or the file of Web.single> [<base>]. `example` is
// examples/js, `cases` is tests/boink/js_component/app. Run by scripts/js-component.sh. Exit 1 on a failed check;
// with FIRST=1 it ends there (the mutants).
import http from 'node:http';
import { readFileSync, statSync } from 'node:fs';
import path from 'node:path';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [app, at, base = ''] = process.argv.slice(2);
const single = statSync(at).isFile();
const mime = { '.js': 'text/javascript', '.wasm': 'application/wasm', '.html': 'text/html; charset=utf-8', '.css': 'text/css' };
const asked = [];
const server = http.createServer((req, res) => {
  const p = new URL(req.url, 'http://x').pathname.slice(base.length);
  asked.push(p);
  const file = single ? at : path.join(at, p === '/' || p === '' ? 'index.html' : p);
  try {
    res.writeHead(200, { 'content-type': mime[path.extname(file)] ?? 'text/plain' }).end(readFileSync(file));
  } catch {
    res.writeHead(404).end();
  }
});
await new Promise((r) => server.listen(0, '127.0.0.1', r));
const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
const errors = [];
page.on('pageerror', (e) => errors.push(`page: ${e.message}`));
page.on('console', (m) => m.type() !== 'info' && errors.push(m.text()));

let fails = 0;
async function is(what, probe, want) {
  let got;
  for (let i = 0; i < 400; i++) {
    try {
      got = await probe();
    } catch (e) {
      got = e.message;
    }
    if (JSON.stringify(got) === JSON.stringify(want)) return console.log(`PASS ${app}: ${what}`);
    await new Promise((r) => setTimeout(r, 25));
  }
  fails++;
  console.log(`FAIL ${app}: ${what}\n  got  ${JSON.stringify(got)}\n  want ${JSON.stringify(want)}`);
  if (process.env.FIRST) {
    await browser.close();
    process.exit(1);
  }
}
const text = (sel) => () => page.locator(sel).textContent();
const says = async (what, ...words) => {
  await is(what, async () => errors.length === 1 && words.every((w) => errors[0].includes(w)), true);
  if (errors.length !== 1) console.log(`  the console: ${JSON.stringify(errors)}`);
  errors.length = 0;
};
const quiet = (what) => is(`${what}: the console says nothing`, async () => errors, []);
const loadsOf = (name) => asked.filter((p) => p.includes(`/${name}.`)).length;

await page.goto(`http://127.0.0.1:${server.address().port}${base}/`);

if (app === 'example') {
  await is('the chart is in the page', () => page.locator('.chart rect').count(), 3);
  await is('a prop with a static text', () => page.locator('.chart svg').getAttribute('aria-label'), 'Visits');
  await is('the content between the tags is not shown', () => page.locator('.chart p').isVisible(), false);
  await page.locator('.chart rect').nth(1).click();
  await is('a click in the chart comes to the model', text('#picked'), 'Tue');
  await is('and back to the chart', () => page.locator('.chart rect').evaluateAll((all) => all.map((r) => r.getAttribute('class'))), ['', 'picked', '']);
  await page.click('#clear');
  await is('the model changes the chart', () => page.locator('.chart rect.picked').count(), 0);
  await page.click('#add');
  await is('a new list comes to the chart', () => page.locator('.chart rect').count(), 4);
  await is('the file defines the element', () => page.evaluate(() => !!customElements.get('my-switch')), true);
  await page.locator('#dark label').click();
  await is('a web component changes the model', () => page.locator('main').getAttribute('class'), 'dark');
  await is('its tag is the one that the file names', () => page.locator('#dark').evaluate((n) => n.localName), 'my-switch');
  await quiet('the example');
}

if (app === 'cases') {
  // The calls that the instance `label` got.
  const log = (label, n = 0) => () => page.evaluate(([label, n]) => window.glues?.filter((g) => g.label === label)[n]?.log, [label, n]);
  const start = (props) => `start ${JSON.stringify(props)}`;
  const send = (label, values) => page.evaluate(([label, values]) => glues.filter((g) => g.label === label).at(-1).send(values), [label, values]);
  const long = `it's "$5"`;
  // Roc writes the fields in the order of their names.
  const first = { count: 3, flag: true, label: long, ratio: 0.5, small: 1, tag: { Rgb: [1, 2] }, text: 'a "b"\n<c>' };

  await is('an element that a lazy loader defines after the load is no error', async () => [await page.evaluate(() => !!customElements.get('slow-tag')), errors.filter((e) => e.includes('JS TAG'))], [true, []]);
  await is('the start has all props, each with its value', log(long), [start(first)]);
  await is('its element has the id, the classes and `data-x`', () => page.locator('#echo').evaluate((n) => [n.localName, n.className, n.dataset.x, n.checkVisibility()]), ['boink-js', 'wide', '1', true]);
  await is('a default export that is a variable', text('#named p'), 'named fallback');
  await is('and it shows the fallback', () => page.locator('#named p').isVisible(), true);
  await says('a text in a variable', 'Named.js', 'JS DEFAULT', "export default 'my-tag';");

  await page.click('#other');
  await is('a class on the element follows the model', () => page.locator('#echo').getAttribute('class'), 'wide odd');
  await is('no `update` for a change that no prop reads', log(long), [start(first)]);

  await page.click('#upper');
  const upper = { ...first, text: 'A "B"\n<C>', small: 2 };
  await is('two props that a handler changes are one `update`', log(long), [start(first), `update ${JSON.stringify(upper)}`]);

  const inside = await page.evaluate((long) => {
    const g = glues.find((g) => g.label === long);
    const before = g.log.length;
    g.send({ text: 'sent', small: 9, nobody: 1 });
    return [g.log.length - before, document.querySelector('#model').textContent];
  }, long);
  await is('`send` writes all binds that it names before it returns, and `update` comes later', async () => inside, [0, 'sent|9|1']);
  await is('`update` has what was sent', async () => (await log(long)()).at(-1), `update ${JSON.stringify({ ...first, text: 'sent', small: 9 })}`);
  await is('a component of boink passes its bind on', async () => (await log('box')()).at(-1), 'update {"label":"box","text":"sent"}');
  await send('box', { text: 'from box' });
  await is('and takes the value', text('#model'), 'from box|9|1');
  await quiet('a name with no bind');

  await send(long, { text: 'good', small: 300 });
  await is('a value of a wrong type changes nothing, and the others are written', text('#model'), 'good|9|1');
  await says('a value of a wrong type', 'Page.boink:', 'Echo.js sends `small`: ');
  await page.click('#nan');
  await says('a value that JSON cannot hold', 'props', 'no JSON value');
  await is('the glue keeps the last props', async () => (await log(long)()).at(-1), `update ${JSON.stringify({ ...first, text: 'good', small: 9 })}`);

  const row = (label) => page.evaluate((label) => glues.filter((g) => g.label === label).map((g) => g.log), label);
  await page.click('#swap');
  await is('a move in a keyed each keeps the instances', async () => [await row('1'), await row('2'), await page.locator('#rows li').evaluateAll((all) => all.map((n) => n.textContent))], [[['start {"label":"1","text":"one"}']], [['start {"label":"2","text":"two"}']], ['start {"label":"2","text":"two"}', 'start {"label":"1","text":"one"}']]);
  await send('2', { text: 'zwei' });
  await is('a bind of an item', async () => (await row('2'))[0].at(-1), 'update {"label":"2","text":"zwei"}');

  await page.click('#toggle');
  await is('`{#if}` ends the instance', async () => (await log('if')()).at(-1), 'destroy');
  await is('and an ended one cannot write', () => page.evaluate(() => (glues.find((g) => g.label === 'if').send({ text: 'ghost' }), document.querySelector('#model').textContent)), 'good|9|1');
  await page.click('#toggle');
  await is('a new one starts with the values of now', log('if', 1), ['start {"label":"if","text":"good"}']);

  await is('a function declaration as the default export', () => page.locator('#thrower div').textContent(), 'n 1');
  await page.click('#other');
  await is('an error in `update` shows the fallback', async () => [await page.locator('#thrower p').isVisible(), await text('#thrower p')(), await page.locator('#thrower div').count(), await page.evaluate(() => window.thrown)], [true, 'fallback 2', 0, 'destroyed']);
  await says('an error in `update`', 'Thrower.js', 'two');
  await page.evaluate(() => thrower({ text: 'ghost' }));
  await page.click('#other');
  await is('a failed instance cannot write, and no new one starts', async () => [await text('#model')(), await text('#thrower')()], ['good|9|3', 'fallback 3']);

  if (!single) await is('no request for a file that the page does not use', async () => [loadsOf('Late'), loadsOf('Lost')], [0, 0]);
  await page.click('#late-on');
  await is('a file loads when its element comes', () => page.evaluate(() => window.lateLoads), 1);
  await is('a slow file: the content between the tags', () => page.locator('#late boink-js').evaluate((n) => [n.checkVisibility(), n.textContent]), [true, 'wait']);
  await is('a function that gives a promise: the fallback', () => page.locator('#later').evaluate((n) => [n.textContent, n.firstElementChild.checkVisibility()]), ['later fallback', true]);
  await is('it and a file that defines no element of its name are in the console', async () => errors.map((e) => [/\w+\.js/, /JS TAG.*<no-such>|gives a promise/].map((r) => e.match(r)?.[0])).sort(), [['Later.js', 'gives a promise'], ['Lost.js', 'JS TAG: nothing defines the element <no-such>']]);
  errors.length = 0;
  await page.click('#late-on');
  await page.evaluate(() => lateGo());
  await new Promise((r) => setTimeout(r, 100));
  await is('an element that left while its file loaded never starts', () => page.evaluate(() => window.lateStarts), undefined);
  await page.click('#late-on');
  await is('the next one starts, and the file loads one time', async () => [await text('#late boink-js div')(), await page.evaluate(() => window.lateLoads)], ['late 3', 1]);
  await says('the promise again', 'Later.js');

  await send('ev', { tick: 3 });
  await is('a name with a handler runs it with its value', text('#ticked'), '3');
  await says('and the handler has a `Ctx`', 'tick 3');
  await send('ev', { small: 7, tick: 4, nobody: 1 });
  await is('a bind and a handler of one `send`, and a name with neither', async () => [(await text('#model')()).split('|')[1], await text('#ticked')()], ['7', '7']);
  await says('and the handler runs one time', 'tick 4');
  await send('ev', { tick: 'no number' });
  await says('a value of a wrong type runs no handler', 'Page.boink:', 'Echo.js sends `tick`: ');
  await is('and writes nothing', text('#ticked'), '7');
}

await is('the render law holds', () => page.evaluate(() => window.app?.law?.fails ?? 0), 0);
if (base) await is('the page of the file is adopted', () => page.evaluate(() => [window.app.hydration.hydrated, window.app.hydration.error]), [true, null]);
await browser.close();
server.close();
process.exit(fails ? 1 : 0);
