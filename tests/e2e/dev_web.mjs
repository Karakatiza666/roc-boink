// The D1 and D2 gates of `boink dev` on the web host (docs/TEMPLATES_DESIGN.md 12.1), run by
// scripts/dev-web.sh: node dev_web.mjs <L3 url> <L3 dir> <template url> <template dir>
// Each dir is a copy of an app that `boink dev` serves at its url. The test edits the copies:
//   1. an edit of the L3 app.roc reaches the page (a reload with the new build);
//   2. a syntax error shows the overlay, the page is not loaded again and still works;
//   3. the fix removes the overlay and the page has the new build;
//   4. level 2 (D2): a static text edit, a class edit and a moved hole in TodoMvc.boink reach
//      the page with no build (the terminal shows no new build), the todos stay, a new page
//      gets the edits, and the median time from save to paint is under 100 ms;
//      the copy's todo item has `animate:flip` (dev-web.sh), and an edit of its value is level 2
//      too: the items get the new `data-boink-animate` spec with no build;
//      then an edit of a hole in TodoMvc.boink (code) is level 1: a build and a new page;
//   5. an error in a hole shows the overlay (at TodoMvc.boink), the page still works; the fix
//      removes it with no build (its code is the running build's: level 2);
//   6. level 3 (D4d): the L3 todos stay over a build and over an edit of the view, the terminal
//      says `kept (N bytes)`, a browser refresh keeps them, and a field rename in `Model`
//      starts fresh with the reason over the page (a notice that takes no clicks) and in the
//      terminal. The template's todos stay over its builds too;
//   7. (D4e web) a handler edit in TodoMvc.boink (code: a build) keeps the template's todos,
//      the new handler runs, and the terminal says `kept (N bytes)`.
// It prints the time from each save to the new page. Exit 1 on a failed check.
import { readFileSync, writeFileSync } from 'node:fs';
import { browserEnv } from '../../scripts/browser-env.mjs';

const { chromium } = await import(process.env.PW);
const [l3Url, l3Dir, boinkUrl, boinkDir] = process.argv.slice(2);
const STEP_MS = 30000;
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

function edit(file, from, to) {
  const text = readFileSync(file, 'utf8');
  if (!text.includes(from)) throw new Error(`${file} has no ${from}`);
  writeFileSync(file, text.replace(from, to));
}

const browser = await chromium.launch({ env: browserEnv() });
const page = await browser.newPage();
page.on('pageerror', (e) => console.log('pageerror:', e.message));
const text = (sel) => page.evaluate((s) => document.querySelector(s)?.textContent ?? null, sel);
const overlay = () => text('#boink-dev-overlay');
const mark = () => page.evaluate(() => window.boinkTestMark ?? null);
const setMark = (v) => page.evaluate((x) => (window.boinkTestMark = x), v);
const count = (sel) => page.evaluate((s) => document.querySelectorAll(s).length, sel);
// The lines of the template app's terminal (dev-web.sh writes it next to the copy).
const logLines = (re) => (readFileSync(`${boinkDir}.log`, 'utf8').match(re) ?? []).length;
const builds = () => logLines(/boink dev: build \d+ ok/g);
const markups = () => logLines(/boink dev: markup \d+ with no build/g);
const l3Lines = (re) => (readFileSync(`${l3Dir}.log`, 'utf8').match(re) ?? []).length;
const notice = () => text('#boink-dev-notice');

// Save with `save`, then the ms until the first animation frame after the DOM has what the
// JS expression `probe` asks for (a MutationObserver in the page); null after STEP_MS.
async function saveToPaint(save, probe) {
  await page.evaluate((p) => {
    window.boinkPainted = null;
    const ok = new Function(`return (${p})`);
    const obs = new MutationObserver(() => {
      if (window.boinkPainted !== null || !ok()) return;
      obs.disconnect();
      requestAnimationFrame(() => (window.boinkPainted = performance.timeOrigin + performance.now()));
    });
    obs.observe(document.documentElement, { subtree: true, childList: true, characterData: true, attributes: true });
  }, probe);
  const t0 = Date.now();
  save();
  if (!(await until(async () => (await page.evaluate(() => window.boinkPainted)) !== null))) return null;
  return Math.round((await page.evaluate(() => window.boinkPainted)) - t0);
}

async function addTodo(title) {
  await page.fill('.new-todo', title);
  await page.press('.new-todo', 'Enter');
}

// Part 7 (D4e, web). DEV_WEB_PART=7 runs only this part, after two todos in the template page.
async function partD4e(boink) {
  let t0;
  // D4e (web): a code edit of what a handler calls is a build, and the template keeps its todos
  // (An edit of the handler text in the markup is level 2, a markup swap with no build; the
  // handler calls new_todo, a function of the script, so its edit needs a build.)
  const tplKept = () => logLines(/boink dev: kept \(\d+ bytes\)/g);
  const tplKept0 = tplKept();
  const builds1 = builds();
  const total = await count('.todo-list li');
  await setMark('handler');
  t0 = Date.now();
  edit(boink, 'title, done: Bool.False', 'title: "${title}!", done: Bool.False');
  check(await until(async () => (await mark()) === null && builds() === builds1 + 1), `D4e: the handler's code edit ran a build and loaded the page (${Date.now() - t0} ms)`);
  check(await until(async () => (await count('.todo-list li')) === total), `D4e: the ${total} todos stay over the handler edit`);
  await addTodo('new');
  check(await until(async () => (await count('.todo-list li')) === total + 1 && (await text('.todo-list li:last-child label')) === 'new!'), 'D4e: the new handler behaviour runs (the new todo is "new!")');
  check(await until(async () => tplKept() > tplKept0), 'D4e: the terminal says kept (N bytes)');
}

try {
  if (process.env.DEV_WEB_PART === '7') {
    await page.goto(boinkUrl);
    await until(async () => (await text('h1')) === 'todos');
    await addTodo('one');
    await addTodo('two');
    check(await until(async () => (await count('.todo-list li')) === 2), 'part 7 setup: two todos');
    await partD4e(`${boinkDir}/TodoMvc.boink`);
    throw new Error('part 7 only');
  }
  // ---- L3: examples/todomvc/app.roc
  const app = `${l3Dir}/app.roc`;
  await page.goto(l3Url);
  check(await until(async () => (await text('h1')) === 'todos'), 'L3 page loads');
  await setMark('before');
  let t0 = Date.now();
  edit(app, 'Html.text("todos")', 'Html.text("todos edited")');
  const reached = await until(async () => (await text('h1')) === 'todos edited');
  check(reached, `L3 edit reaches the page (${Date.now() - t0} ms from save to paint)`);
  check((await mark()) === null, 'L3 edit loaded the page again');

  await addTodo('one');
  check(await until(async () => (await text('.todo-count'))?.includes('1 item left')), 'L3 page works');
  await setMark('broken');
  const good = readFileSync(app, 'utf8');
  t0 = Date.now();
  writeFileSync(app, good.replace('Html.text("todos edited")', 'Html.text("todos edited"'));
  check(await until(async () => (await overlay())?.includes('build failed')), `syntax error shows the overlay (${Date.now() - t0} ms)`);
  check((await overlay())?.includes('app.roc'), 'the overlay names app.roc');
  await addTodo('two');
  check(await until(async () => (await text('.todo-count'))?.includes('2 items left')), 'the old page still works under the overlay');
  check((await mark()) === 'broken', 'a failed build does not load the page again');
  t0 = Date.now();
  writeFileSync(app, good);
  check(await until(async () => (await mark()) === null && (await overlay()) === null && (await text('h1')) === 'todos edited'), `the fix removes the overlay (${Date.now() - t0} ms)`);

  // ---- level 3 (D4d): the model kept over a build
  check(await until(async () => (await count('.todo-list li')) === 2), 'L3: the two todos stay over the build of the fix');
  const kept = () => l3Lines(/boink dev: kept \(\d+ bytes\)/g);
  const kept0 = kept();
  await setMark('view');
  t0 = Date.now();
  edit(app, 'Html.text("todos edited")', 'Html.text("todos kept")');
  check(
    await until(async () => (await mark()) === null && (await text('h1')) === 'todos kept' && (await count('.todo-list li')) === 2 && (await text('.todo-count')) === '2 items left'),
    `L3: the todos stay over an edit of the view (${Date.now() - t0} ms from save to paint)`,
  );
  check(await until(async () => kept() > kept0), 'L3: the terminal says kept (N bytes)');
  check((await notice()) === null, 'L3: no notice when the model is kept');
  // A third todo after the last build: only a save at the refresh has it.
  await addTodo('three');
  check(await until(async () => (await count('.todo-list li')) === 3), 'L3: three todos before the refresh');
  await setMark('refresh');
  await page.reload();
  check(await until(async () => (await mark()) === null && (await text('h1')) === 'todos kept' && (await count('.todo-list li')) === 3), 'L3: a browser refresh keeps the todos');
  const keptSource = readFileSync(app, 'utf8');
  await setMark('rename');
  t0 = Date.now();
  writeFileSync(app, keptSource.replace(/\bnext_id\b/g, 'next_num'));
  check(await until(async () => (await mark()) === null && (await text('h1')) === 'todos kept' && (await count('.todo-list li')) === 0), `L3: a field rename in Model gives a fresh start (${Date.now() - t0} ms)`);
  check(await until(async () => (await notice())?.includes('not kept:')), `L3: the reason shows over the page (${(await notice()) ?? 'no notice'})`);
  check(await until(async () => l3Lines(/boink dev: not kept: .+; fresh start/g) > 0), 'L3: the terminal says not kept, with the reason');
  await addTodo('after');
  check(await until(async () => (await text('.todo-count')) === '1 item left'), 'L3: the page works under the notice');

  // ---- template: a hole of examples/todomvc_tpl/TodoMvc.boink
  const boink = `${boinkDir}/TodoMvc.boink`;
  await page.goto(boinkUrl);
  await until(async () => (await text('h1')) === 'todos');
  await addTodo('one');
  check(await until(async () => (await text('.todo-count')) === '1 item left'), 'template page loads and works');

  // ---- level 2 (D2): markup edits reach the page with no build, and the todos stay
  const original = readFileSync(boink, 'utf8');
  await addTodo('two');
  check(await until(async () => (await text('.todo-count')) === '2 items left'), 'two todos before the markup edits');
  await setMark('kept');
  const buildsBefore = builds();
  const times = [];
  // A static text edit, several times: the time from the save to the paint of the new text.
  for (const [k, word] of ['todos (dev)', 'todos (dev 2)', 'todos (dev 3)', 'todos (dev 4)', 'todos (dev 5)'].entries()) {
    const ms = await saveToPaint(() => writeFileSync(boink, original.replace('<h1>todos</h1>', `<h1>${word}</h1>`)), `document.querySelector('h1')?.textContent === ${JSON.stringify(word)}`);
    times.push(ms);
    if (k === 0) check(ms !== null, `a static text edit reaches the page (${ms} ms from save to paint)`);
  }
  check((await mark()) === 'kept', 'the text edit did not load the page again');
  check(await count('.todo-list li') === 2 && (await text('.todo-count')) === '2 items left', 'the todos typed before the text edit are there');
  // A class edit.
  let ms = await saveToPaint(() => edit(boink, 'class="todo-count"', 'class="todo-count dev-l2"'), `!!document.querySelector('.todo-count.dev-l2')`);
  check(ms !== null, `a class edit reaches the page (${ms} ms from save to paint)`);
  times.push(ms);
  check((await mark()) === 'kept' && (await count('.todo-list li')) === 2, 'the class edit kept the page and its todos');
  // A static directive (animate:flip on the todo item): its value is markup too.
  const flipOf = () => page.evaluate(() => [...document.querySelectorAll('.todo-list li')].map((e) => e.getAttribute('data-boink-animate')));
  // The html.Anim spec (E5: the html schema's engine); boink folds it from the schema's template.
  const frames = 'frames=0%25{transform:translate(var(--boink-dx),var(--boink-dy))%20scale(var(--boink-sx),var(--boink-sy))}';
  const flip0 = `keyframes duration=400 delay=0 easing=cubic-bezier(0.33,1,0.68,1) ${frames}`;
  const flip1 = `keyframes duration=123 delay=0 easing=linear ${frames}`;
  check((await flipOf()).every((v) => v === flip0), `the todo items have animate:flip (${JSON.stringify(await flipOf())})`);
  ms = await saveToPaint(() => edit(boink, '<li animate:flip class:', '<li animate:flip={{ duration: 123, easing: "linear" }} class:'), `[...document.querySelectorAll('.todo-list li')].every((e) => e.getAttribute('data-boink-animate') === ${JSON.stringify(flip1)})`);
  check(ms !== null, `an edit of the animate:flip value reaches the page (${ms} ms from save to paint)`);
  times.push(ms);
  check((await mark()) === 'kept' && (await count('.todo-list li')) === 2, 'the directive edit kept the page and its todos');
  // A moved hole: the All and Active links swap places, so boink numbers their holes and
  // handlers the other way; their old functions must stay with them.
  const all = '<li><a href="#/" class:selected={filter == "all"} onclick={|_| filter = "all"}>All</a></li>';
  const active = '<li><a href="#/active" class:selected={filter == "active"} onclick={|_| filter = "active"}>Active</a></li>';
  ms = await saveToPaint(() => edit(boink, `${all}\n\t\t\t\t${active}`, `${active}\n\t\t\t\t${all}`), `!!document.querySelector('.filters li:first-child a[href="#/active"]')`);
  check(ms !== null, `a moved hole reaches the page (${ms} ms from save to paint)`);
  // One todo done: the Active filter shows one item. A link with the other link's hole and
  // handler would set "all" and show both.
  await page.click('.todo-list li:first-child .toggle');
  await until(async () => (await text('.todo-count')) === '1 item left');
  await page.click('.filters a[href="#/active"]');
  check(await until(async () => (await text('.filters a.selected')) === 'Active' && (await count('.todo-list li')) === 1), 'the moved link keeps its own hole and handler (Active shows 1 of 2)');
  await page.click('.filters a[href="#/"]');
  check(await until(async () => (await text('.filters a.selected')) === 'All' && (await count('.todo-list li')) === 2), 'the other moved link keeps its own (All shows 2)');
  // The page still works on the new op list.
  await addTodo('three');
  check(await until(async () => (await text('.todo-count')) === '2 items left' && (await count('.todo-list li')) === 3), 'the page works after the markup edits');
  check(builds() === buildsBefore, `no build ran for the markup edits (builds: ${buildsBefore} before, ${builds()} after)`);
  check(markups() >= 8, `boink sent each markup edit with no build (${markups()} markup lines)`);
  // A page loaded now gets the markup in "hello" (its wasm has the build's markup).
  await page.reload();
  // The todos stay over the reload (level 3), so the count shows with the class edit.
  check(await until(async () => (await text('h1')) === 'todos (dev 5)' && (await count('.todo-count.dev-l2')) === 1 && (await count('.todo-list li')) === 3), 'a new page gets the markup edits, and the todos stay');
  // Back to the original markup, still with no build.
  writeFileSync(boink, original);
  check(await until(async () => (await text('h1')) === 'todos'), 'the original markup is back with no build');
  check(builds() === buildsBefore, 'no build for the way back');
  const sorted = times.filter((x) => x !== null).sort((x, y) => x - y);
  console.log(`save to paint, level 2 (ms): ${times.join(' ')}; min ${sorted[0]}, median ${sorted[sorted.length >> 1]}, max ${sorted[sorted.length - 1]}`);
  check(sorted.length === times.length && sorted[sorted.length >> 1] < 100, 'level 2: the median save to paint is under 100 ms');
  // The todos stay over the reload above (level 3): one more.
  const items = await count('.todo-list li');
  await addTodo('one');
  check(await until(async () => (await count('.todo-list li')) === items + 1), 'the page works after the way back');

  // ---- a code edit is level 1: a build and a new page
  await setMark('before');
  t0 = Date.now();
  edit(boink, '" items left"', '" items to do"');
  check(await until(async () => (await mark()) === null && (await text('h1')) === 'todos'), `hole edit loads the page again (${Date.now() - t0} ms from save to paint)`);
  await addTodo('one');
  check(await until(async () => / items to do$/.test((await text('.todo-count')) ?? '') && (await count('.todo-list li')) === items + 2), 'hole edit reaches the page, and the todos stay (level 3)');
  check(builds() === buildsBefore + 1, 'the hole edit ran a build (level 1)');

  await setMark('broken');
  const goodBoink = readFileSync(boink, 'utf8');
  t0 = Date.now();
  writeFileSync(boink, goodBoink.replace('<strong>{left(model)}</strong>', '<strong>{left(model) +}</strong>'));
  check(await until(async () => (await overlay())?.includes('TodoMvc.boink')), `a hole error shows the overlay at TodoMvc.boink (${Date.now() - t0} ms)`);
  await addTodo('two');
  check(await until(async () => (await count('.todo-list li')) === items + 3), 'the old template page still works under the overlay');
  check((await mark()) === 'broken', 'a failed template build does not load the page again');
  writeFileSync(boink, goodBoink);
  // The fix gives the code of the running build again, so it is level 2: no build, no new page.
  const before = builds();
  check(await until(async () => (await overlay()) === null), 'the hole fix removes the overlay');
  check((await mark()) === 'broken' && builds() === before && (await count('.todo-list li')) === items + 3, 'the hole fix needs no build: the page and its todos stay');

  await partD4e(boink);
} catch (e) {
  if (e.message !== 'part 7 only') {
    console.log(`FAIL ${e.message}`);
    fails++;
  }
} finally {
  await browser.close();
}
console.log(fails ? `${fails} check(s) failed` : 'all checks passed');
process.exit(fails ? 1 : 0);
