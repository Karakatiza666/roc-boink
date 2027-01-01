// tests/live/yard under `boink dev` in headless Chromium: the running game takes a changed level.
//   node tests/live/live.mjs BOINK ROC [PORT]     PW names Playwright (tests/live/run.sh)
//
// The game has no GPU here. It steps and draws nothing, and the page has the state as text.
//
// | Change | Expected |
// | --- | --- |
// | the start of a crate, while the first or a later build runs | one more build, and the page has it |
// | the table under a crate goes down, in Yard.rocl | no build. The same page goes on, and the crate falls to the table |
// | the start of the other crate | no build. This crate falls from its new start, and the first one stays |
// | one more crate, and one goes | no build. The new one falls, the other one is gone |
// | a size is negative | no build. The text names the line, and the game goes on |
// | the size is right again | no build, and the text goes |
// | a size is a loop with no end | roc stops at the limit of memory. The text names the file, no build follows, and the game goes on |
// | Place.roc changes | a build. The game goes on, because its state goes over the build |
// | a level is saved, and `boink check` runs before `boink dev` sees it | no build. The page has the new level |
// | the page loads again after a change with no build | the level is the newest |
// | Shed.rocl, which the game draws and does not take while it runs | a build. While it is the same, the rows above need none |
// | the kind of the level gets a tag | a build, and a line says why |
// | Place.roc uses `Yard.built` in an `expect` too | a changed value needs no build |
// | Place.roc uses `Yard.built` twice | a changed value needs a build, and a line names the two places |
// | an entity gets another type | the game starts again, and a line says why |
// | the game crashes at a step | `boink dev` says the message, once for the page |
//
// The times from the save to the new state in the page go to stdout.
import { spawn, spawnSync } from 'node:child_process';
import { cpSync, existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { loadavg } from 'node:os';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '../..');
const [boink, roc] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const port = process.argv[4] ?? '8957';
const { browserEnv } = await import(path.join(root, 'scripts/browser-env.mjs'));
const { chromium } = await import(process.env.PW);
// As deep as tests/live/yard, because the headers have relative paths.
const app = path.join(root, '.tmp/live/yard');
rmSync(app, { recursive: true, force: true });
cpSync(path.join(root, 'tests/live/yard'), app, { recursive: true, filter: (p) => !p.includes('.boink') });
const file = (name) => {
  const at = path.join(app, name);
  let text = readFileSync(at, 'utf8');
  return (from, to) => {
    if (!text.includes(from)) throw new Error(`${name} has no ${from}`);
    text = text.replace(from, to);
    writeFileSync(at, text);
    return Date.now();
  };
};
const level = file('Yard.rocl');
const place = file('Place.roc');
const shed = file('Shed.rocl');

let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${what}`);
  if (!ok) fails++;
};
const until = async (probe, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 20))) if (await probe()) return true;
  return false;
};

let log = '';
const dev = spawn(boink, ['dev', `--roc=${roc}`, `--port=${port}`, '--max-seconds=900', path.join(app, 'app.roc')], { cwd: root, env: { ...process.env, BOINK_ROC_MEMORY_MB: '3500' } });
for (const out of [dev.stdout, dev.stderr]) out.on('data', (d) => (log += d));
const builds = () => [...log.matchAll(/build (\d+) (ok|failed) in (\d+) ms/g)].length;
const browser = await chromium.launch({ env: browserEnv() });
try {
  // The plugin has read the level: its module is there.
  const read = await until(() => existsSync(path.join(app, '.boink/app/Yard.roc')), 600000);
  level('at(3, 4, 0)', 'at(2, 4, 0)');
  check(read && builds() === 0, 'a level is saved in the first build');
  check(await until(() => builds() === 2, 600000), 'and there is a second build');
  const page = await browser.newPage();
  page.on('console', (m) => (log += `page: ${m.text()}\n`));
  await page.goto(`http://localhost:${port}/`);
  // The text of Place.status: the steps, and x and y of each crate in tenths.
  const seen = async () => {
    const text = (await page.evaluate(() => document.getElementById('status')?.textContent).catch(() => '')) ?? '';
    const [, state, fault, steps, crates] = /^(\S+) fault=(.*) steps=(\d+) crates=(.*)$/.exec(text) ?? [];
    return { text, state, fault, steps: Number(steps), crates: (crates ?? '').split(' ').filter(Boolean).map((c) => c.split(',').map(Number)).sort(([a], [b]) => a - b) };
  };
  const at = (crates, wanted) => crates.length === wanted.length && wanted.every(([x, y], i) => Math.abs(crates[i][0] - x) <= 1 && Math.abs(crates[i][1] - y) <= 1);
  const rests = async (wanted, ms, what) => {
    const ok = await until(async () => at((await seen()).crates, wanted), ms);
    check(ok, `${what}: ${(await seen()).text}`);
  };
  const mark = () => page.evaluate(() => (window.same = true));
  const same = () => page.evaluate(() => window.same === true).catch(() => false);

  await rests([[-30, 19], [20, 4]], 120000, 'the crates lie on the table and on the floor');
  level('at(2, 4, 0)', 'at(3, 4, 0)');
  await rests([[-30, 19], [30, 4]], 60000, 'a crate has a new start');
  const first = builds();
  place('Place.W', 'Place.W');
  await new Promise((r) => setTimeout(r, 1000));
  level('at(3, 4, 0)', 'at(2, 4, 0)');
  check(builds() === first && (await until(() => builds() === first + 2, 300000)), 'a level is saved in a later build, and there is one more build');
  level('at(2, 4, 0)', 'at(3, 4, 0)');
  await rests([[-30, 19], [30, 4]], 60000, 'the crate is back');
  await mark();
  const before = await seen();

  const values = async (what, saved, changed) => {
    const old = builds();
    const ok = await until(async () => changed(await seen()), 60000);
    const ms = Date.now() - saved;
    check(ok && builds() === old && (await same()), `${what}: no build, the same page: ${(await seen()).text}`);
    const own = [...log.matchAll(/values with no build in (\d+) ms/g)].at(-1)?.[1];
    console.log(`live: ${what}: ${ms} ms from the save to the page, ${own} ms of it without a build in boink dev, load ${loadavg()[0].toFixed(0)}`);
  };
  let saved = level('at(-3, 1, 0)', 'at(-3, 0.5, 0)');
  await values('the table goes down', saved, (s) => s.crates[0]?.[1] < 18);
  await rests([[-30, 14], [30, 4]], 10000, 'the first crate fell to the table, and the other one stayed');
  check((await seen()).steps > before.steps, 'the steps go on');

  saved = level('at(3, 4, 0)', 'at(4, 6, 0)');
  await values('the start of a crate', saved, (s) => s.crates.some(([x, y]) => x === 40 && y > 10));
  await rests([[-30, 14], [40, 4]], 10000, 'only this crate fell again');

  saved = level('\tThing.prop(Box({ hx: 0.4, hy: 0.4, hz: 0.4 })).at(-3, 4, 0).is(Kind.Crate)\n', '\tThing.prop(Box({ hx: 0.4, hy: 0.4, hz: 0.4 })).at(0, 4, 0).is(Kind.Crate)\n');
  await values('one crate goes, and one comes', saved, (s) => s.crates.some(([x]) => x === 0) && !s.crates.some(([x]) => x === -30));
  await rests([[0, 4], [40, 4]], 10000, 'the new crate fell');
  const steps = (await seen()).steps;

  let old = builds();
  level('wall(1, 0.5, 1)', 'wall(1, -0.5, 1)');
  check((await until(async () => /Yard\.rocl:13: /.test(log), 60000)) && builds() === old, 'a wrong size is an error at Yard.rocl:13 with no build');
  const report = () => page.evaluate(() => document.getElementById('boink-dev-overlay')?.textContent ?? '');
  check((await until(async () => /Yard\.rocl:13: /.test(await report()), 5000)) && (await same()) && (await seen()).state === 'ready', 'the page shows the report and goes on');
  level('wall(1, -0.5, 1)', 'wall(1, 0.5, 1)');
  check((await until(async () => !(await report()), 60000)) && builds() === old && (await same()), 'the repaired file needs no build, and the report goes');
  const made = 'built : Level.Built(Kind)\n';
  const loop = 'grow : U64 -> List(U64)\ngrow = |n| {\n\tvar $l = [n]\n\twhile $l.len() > 0 {\n\t\t$l = $l.append(n)\n\t}\n\t$l\n}\n\n';
  const refused = () => log.split('boink dev: the values failed').length - 1;
  const before_loop = refused();
  const told = /ROC LIMIT[^]*Yard\.rocl:1[^]*more than 3\.5 GB[^]*Changed since the last good build: Yard\.rocl/;
  level(made, loop + made);
  level('wall(1, 0.5, 1)', 'wall(grow(1).len().to_f32(), 0.5, 1)');
  check(await until(() => told.test(log), 90000), 'a loop with no end in a level reaches the limit of memory');
  check((await until(async () => told.test(await report()), 5000)) && (await same()) && (await seen()).state === 'ready', 'the page shows this too and goes on');
  await new Promise((r) => setTimeout(r, 1500));
  check(builds() === old && refused() === before_loop + 1, `nothing runs into the limit again: ${builds() - old} builds, ${refused() - before_loop} reports`);
  level('wall(grow(1).len().to_f32(), 0.5, 1)', 'wall(1, 0.5, 1)');
  level(loop, '');
  check((await until(async () => !(await report()), 60000)) && builds() === old && (await same()), 'the level with no loop needs no build');
  place('steps: 0 }', 'steps: 0 + 0 }');
  check(await until(async () => builds() === old + 1 && !(await same()) && (await seen()).state === 'ready', 300000), 'a change of Place.roc builds');
  check((await seen()).steps > steps, `the steps go on after the build: ${(await seen()).text}`);
  await rests([[0, 4], [40, 4]], 10000, 'the crates are where they were');

  // `boink check` writes the new module of the level into .boink/app before `boink dev` looks.
  await mark();
  dev.kill('SIGSTOP');
  saved = level('at(4, 6, 0)', 'at(2, 6, 0)');
  spawnSync(boink, ['check', `--roc=${roc}`, path.join(app, 'app.roc')], { cwd: root });
  dev.kill('SIGCONT');
  await values('a value after that build, with a `boink check` that was first', saved, (s) => s.crates.some(([x]) => x === 20));
  await page.reload();
  await rests([[0, 4], [20, 4]], 60000, 'a page that loads again has the newest level');

  old = builds();
  shed('wall(1, 2, 1)', 'wall(1, 3, 1)');
  check((await until(() => builds() === old + 1, 300000)) && (await until(async () => (await seen()).state === 'ready', 60000)), 'a level that the game does not take needs a build');

  old = builds();
  level('Kind := [Crate]', 'Kind := [Crate, Lamp]');
  check((await until(() => builds() === old + 1, 300000)) && log.includes('a build, because a type of Yard.rocl changed'), 'a new tag of the kind needs a build, and a line says so');

  old = builds();
  place('world : Level.Built(Yard.Kind)', 'expect Yard.built.len() > 0\n\nworld : Level.Built(Yard.Kind)');
  check((await until(() => builds() === old + 1, 300000)) && (await until(async () => (await seen()).state === 'ready', 60000)), 'a new `expect` with the value is a build');
  await mark();
  saved = level('at(2, 6, 0)', 'at(2.5, 6, 0)');
  await values('a value that an `expect` reads too', saved, (s) => s.crates.some(([x]) => x === 25));

  old = builds();
  place('level.add_plain(sim).0', '(if (level.len() == 99) Yard.built else level).add_plain(sim).0');
  check(await until(() => builds() === old + 1, 300000), 'the change of Place.roc builds');
  level('at(2.5, 6, 0)', 'at(1.5, 6, 0)');
  const uses = readFileSync(path.join(app, 'Place.roc'), 'utf8').split('\n').flatMap((l, i) => (l.includes('Yard.built') && !l.startsWith('expect') ? [`Place.roc:${i + 1}`] : []));
  check((await until(() => builds() === old + 2, 300000)) && log.includes(`a build, because the app has \`Yard.built\` at 2 places: ${uses.join(', ')}\n`), `a second use of Yard.built needs a build, and a line names ${uses.join(' and ')}`);

  await until(async () => (await seen()).steps > 60, 60000);
  const lines = log.length;
  place('look : Look, row : U64 }', 'look : Look, row : U64, hp : U8 }');
  place('look, row: row.number }', 'look, row: row.number, hp: 1 }');
  check(await until(() => /not kept: /.test(log.slice(lines)), 300000), `a crate of another type starts the game again: ${/not kept: .*/.exec(log.slice(lines))?.[0]}`);
  check(await until(async () => (await seen()).state === 'ready' && (await seen()).crates.length === 2, 60000), `and the new game runs: ${(await seen()).text}`);

  place('steps: w.steps + 1', 'steps: if (w.steps % 50 == 49) crash "no more steps" else w.steps + 1');
  check(await until(() => log.includes('boink dev: the app crashed: no more steps\n'), 300000), 'a crash of the game is told');
  // It starts again after a crash, and crashes again.
  check(await until(() => log.includes('boink: the app stopped: '), 60000), 'the game crashes until it stops');
  await new Promise((r) => setTimeout(r, 1000));
  check(log.split('boink dev: the app crashed: ').length === 2, 'and the crash is told once');
} finally {
  await browser.close();
  dev.kill('SIGTERM');
}
if (fails) console.log(log);
process.exit(fails ? 1 : 0);
