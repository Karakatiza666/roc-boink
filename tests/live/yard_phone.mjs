// tests/live/yard under `boink dev` on an Android phone: the running game takes a changed level.
//   node tests/live/yard_phone.mjs BOINK ROC SERIAL            a phone that is awake and unlocked, or an emulator
//
// | Change | Expected |
// | --- | --- |
// | the start of a crate, ten times | no build. The same process has it, only this crate falls again, and the steps go on |
// | the table under a crate goes down | no build. The crate falls to the table |
// | a size is negative | no build. The terminal and the screen name the line, and the game goes on |
// | the size is right again | no build, and the report goes |
// | the app starts again with no build | it has the newest level |
// | Place.roc changes | a build. The steps go on, because the state goes over the build |
//
// The times from the save to the answer of the app go to stdout.
import { execFileSync, spawn } from 'node:child_process';
import { cpSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { loadavg } from 'node:os';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '../..');
const [boink, roc] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const serial = process.argv[4];
// As deep as tests/live/yard, because the headers have relative paths.
const app = path.join(root, '.tmp/live/yard-phone');
// `.boink` of the last run stays, because it has the host APK. Only the store of the values goes.
rmSync(path.join(app, '.boink/android.live'), { recursive: true, force: true });
cpSync(path.join(root, 'tests/live/yard'), app, { recursive: true, filter: (p) => path.basename(p) !== '.boink' });
const edit = (name, from, to) => {
  const at = path.join(app, name);
  const text = readFileSync(at, 'utf8');
  if (!text.includes(from)) throw new Error(`${name} has no ${from}`);
  writeFileSync(at, text.replace(from, to));
  return Date.now();
};
const level = (from, to) => edit('Yard.rocl', from, to);
// The dump of the screen needs a text that stands still for a while.
edit('Place.roc', '${w.steps.to_str()}', '${(w.steps // 300).to_str()}');

let log = '';
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} yard phone: ${what}`);
  if (!ok) fails++;
};
const until = async (probe, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 5))) if (await probe()) return true;
  return false;
};
const builds = () => [...log.matchAll(/build (\d+) (ok|failed) in (\d+) ms/g)].length;
const taken = () => log.split('the app has them').length - 1;
const adb = (...words) => execFileSync('/opt/android-sdk/platform-tools/adb', ['-s', serial, ...words], { stdio: ['ignore', 'pipe', 'ignore'] }).toString();
const quiet = (...words) => {
  try {
    return adb(...words).trim();
  } catch {
    return '';
  }
};
const screen = () => quiet('exec-out', 'uiautomator dump /data/local/tmp/yard.xml >/dev/null; cat /data/local/tmp/yard.xml; rm -f /data/local/tmp/yard.xml');
const pid = () => quiet('shell', 'pidof dev.boink.host');
// The last text of Place.status on the screen: the steps in 300, and x and y of each crate in tenths.
let last = {};
const look = () => {
  const text = screen();
  const [, state, fault, steps, crates] = /(\w+) fault=([^"]*?) steps=(\d+) crates=([^"]*)/.exec(text) ?? [];
  if (state) last = { state, fault, steps: Number(steps), crates: crates.split(' ').filter(Boolean).map((c) => c.split(',').map(Number)).sort(([a], [b]) => a - b), report: /Yard\.rocl:\d+: [^"]*/.exec(text)?.[0] ?? '' };
  return last;
};
const rests = async (wanted, ms, what) => {
  const at = () => look().crates?.length === wanted.length && wanted.every(([x, y], i) => Math.abs(last.crates[i][0] - x) <= 1 && Math.abs(last.crates[i][1] - y) <= 1);
  check(await until(at, ms), `${what}: ${JSON.stringify(last)}`);
};

const dev = spawn(boink, ['dev', `--roc=${roc}`, '--host=android', `--device=${serial}`, '--max-seconds=1500', path.join(app, 'android.roc')], { cwd: root });
for (const out of [dev.stdout, dev.stderr]) out.on('data', (d) => (log += d));
try {
  // The first start on a device builds its APK.
  check(await until(() => log.includes('started build 1'), 900000), 'the first build');
  await rests([[-30, 19], [30, 4]], 90000, 'the crates lie on the table and on the floor');
  const first = builds();
  const process_of = pid();
  const before = last.steps;

  const times = [];
  for (let k = 1; k <= 10; k++) {
    const had = taken();
    const saved = level(`at(${(29 + k) / 10}, 4, 0)`, `at(${(30 + k) / 10}, 4, 0)`);
    if (!(await until(() => taken() > had, 20000))) break;
    times.push(Date.now() - saved);
    await new Promise((r) => setTimeout(r, 200));
  }
  await rests([[-30, 19], [40, 4]], 30000, 'a crate has its tenth new start, and the other one stays');
  check(times.length === 10 && builds() === first && pid() === process_of, `ten changes with no build, in the same process: ${builds() - first} builds`);
  console.log(`live yard phone: from the save to the app ${times.toSorted((a, b) => a - b).join(' ')} ms, in boink ${[...log.matchAll(/values with no build in (\d+) ms/g)].map((m) => m[1]).join(' ')} ms, load ${loadavg()[0].toFixed(0)}`);

  level('at(-3, 1, 0)', 'at(-3, 0.5, 0)');
  await rests([[-30, 14], [40, 4]], 30000, 'the table goes down, and its crate falls to it');

  level('wall(1, 0.5, 1)', 'wall(1, -0.5, 1)');
  check(await until(() => /^Yard\.rocl:13: /m.test(log), 30000), 'a wrong size is an error at Yard.rocl:13');
  check((await until(() => look().report?.startsWith('Yard.rocl:13: '), 30000)) && last.state === 'ready', `the screen shows it: ${last.report}`);
  await rests([[-30, 14], [40, 4]], 5000, 'and the crates lie as before');
  level('wall(1, -0.5, 1)', 'wall(1, 0.5, 1)');
  check(await until(() => look().report === '', 30000), 'the right size takes the report away');
  await until(() => look().steps > before, 15000);
  check(last.steps > before && last.fault === '' && builds() === first && pid() === process_of, `the steps go on, with no build: ${before} to ${last.steps}`);

  adb('shell', 'am force-stop dev.boink.host; sleep 1; am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n dev.boink.host/.MainActivity');
  last = {};
  await rests([[-30, 14], [40, 4]], 60000, 'the app starts again with the newest level');
  await until(() => look().steps >= 2, 30000);
  const steps = last.steps;
  edit('Place.roc', 'steps: 0 }', 'steps: 0 + 0 }');
  check(await until(() => log.includes(`started build ${first + 1}`), 300000), 'a change of Place.roc is a build');
  last = {};
  await until(() => look().state === 'ready', 60000);
  check(last.steps >= steps, `the steps go on after the build: ${steps} to ${last.steps}`);
} catch (e) {
  check(false, String(e));
} finally {
  const ended = new Promise((r) => dev.on('exit', r));
  dev.kill('SIGTERM');
  await ended;
  writeFileSync(`${app}.log`, log);
  quiet('uninstall', 'dev.boink.host');
}
if (fails) console.log(`The log: ${app}.log`);
process.exit(fails ? 1 : 0);
