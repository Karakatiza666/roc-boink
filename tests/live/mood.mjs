// tests/live/mood under `boink dev`: the running app takes a changed value of a module of a plugin (`plugin.Value`).
//   node tests/live/mood.mjs BOINK ROC web|blitz|dvui [PORT]     PW names Playwright for `web`
//   node tests/live/mood.mjs BOINK ROC android SERIAL            a phone that is awake and unlocked, or an emulator
//
// | Change of scenery/moods.toml | Expected |
// | --- | --- |
// | a number | no build. The same app has it, and its state goes on |
// | a number that is too high | no build. The report has the file, the line and the allowed values, and the app keeps the last number |
// | the number is right again | no build, and the report goes |
// | the name of a picture | a build |
// | a number, and the app starts again with no build | the app has the newest number (web: the page loads again; Android: after a stop) |
// | Sky.roc has `Scenery.rows` at two places | a changed number needs a build, and a line says why |
//
// The times from the save to the new text go to stdout.
import { execFileSync, spawn } from 'node:child_process';
import { chmodSync, cpSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { loadavg } from 'node:os';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '../..');
const [boink, roc] = process.argv.slice(2, 4).map((p) => path.resolve(p));
const host = process.argv[4];
const port = process.argv[5] ?? '8963';
// As deep as tests/live/mood, because the headers have relative paths.
const app = path.join(root, `.tmp/live/mood-${host}`);
rmSync(app, { recursive: true, force: true });
cpSync(path.join(root, 'tests/live/mood'), app, { recursive: true, filter: (p) => path.basename(p) !== '.boink' });
const edit = (name, from, to) => {
  const at = path.join(app, name);
  const text = readFileSync(at, 'utf8');
  if (!text.includes(from)) throw new Error(`${name} has no ${from}`);
  writeFileSync(at, text.replace(from, to));
  return Date.now();
};
const mood = (from, to) => edit('scenery/moods.toml', from, to);

let log = '';
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} ${host}: ${what}`);
  if (!ok) fails++;
};
const until = async (probe, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 5))) if (await probe()) return true;
  return false;
};
const builds = () => [...log.matchAll(/build (\d+) (ok|failed) in (\d+) ms/g)].length;

// A desktop app runs a script that prints its text again and again. On Blitz it is the text of a wrong `expect`.
const script = `${app}.steps`;
const env = { ...process.env };
const args = [];
if (host === 'blitz') {
  writeFileSync(script, 'until 20 expect text #sky "-"\n'.repeat(20000));
  args.push('--', '--boink-ui', script);
} else if (host === 'dvui') {
  const link = `${app}.link.sh`;
  const spec = path.join(root, 'zig-out/dvui-spec-host');
  writeFileSync(link, `#!/bin/sh\ncp "$1" "$1.a" && "${root}/tools/zig/zig" cc -o "$2" "${spec}/host.o" "$1.a" -lm; c=$?; rm -f "$1.a"; exit $c\n`);
  chmodSync(link, 0o755);
  Object.assign(env, { BOINK_DEV_LINK: link, BOINK_MEDIA_LIB: path.join(root, `zig-out/media/${process.arch === 'arm64' ? 'aarch64' : 'x86_64'}-linux/libboink_media.so`) });
  writeFileSync(script, 'sim\n' + 'dev 10\nadvance 10\nawait-work\n'.repeat(20000));
  args.push('--', '--script', script);
}
delete env.DISPLAY;
delete env.WAYLAND_DISPLAY;

const file = path.join(app, host === 'web' ? 'app.roc' : `${host}.roc`);
const dev = spawn(boink, ['dev', `--roc=${roc}`, ...(host === 'web' ? [`--port=${port}`] : host === 'android' ? ['--host=android', `--device=${port}`] : []), ...(host === 'blitz' ? ['--no-host-build'] : []), '--max-seconds=900', file, ...args], { cwd: root, env });
for (const out of [dev.stdout, dev.stderr]) out.on('data', (d) => (log += d));
let browser;
let page;
const adb = (...words) => execFileSync('/opt/android-sdk/platform-tools/adb', ['-s', port, ...words], { stdio: ['ignore', 'pipe', 'ignore'] }).toString();
const seen = async () => {
  if (host === 'android') {
    try {
      return /day \d[^"]*/.exec(adb('exec-out', 'uiautomator dump /data/local/tmp/mood.xml >/dev/null; cat /data/local/tmp/mood.xml; rm -f /data/local/tmp/mood.xml'))?.[0] ?? '';
    } catch {
      return '';
    }
  }
  if (host !== 'web') return log.match(/day \d[^\n"<]*, night [^\n"<]*, taps \d+[^\n"<]*/g)?.at(-1) ?? '';
  return (await page?.evaluate(() => document.getElementById('sky')?.textContent).catch(() => '')) ?? '';
};
const report = async () => (host === 'web' ? await page.evaluate(() => document.getElementById('boink-dev-overlay')?.textContent ?? '') : log);
const has = (part, ms = 20000) => until(async () => (await seen()).includes(part), ms);

try {
  check((await until(() => builds() === 1, 600000)) && log.includes('build 1 ok'), 'the first build');
  if (host === 'web') {
    const { browserEnv } = await import(path.join(root, 'scripts/browser-env.mjs'));
    const { chromium } = await import(process.env.PW);
    browser = await chromium.launch({ env: browserEnv() });
    page = await browser.newPage();
    page.on('console', (m) => (log += `page: ${m.text()}\n`));
    await page.goto(`http://localhost:${port}/`);
  }
  // The first start on a device builds its APK.
  if (host === 'android') await until(() => log.includes('started build 1'), 600000);
  check(await has('day 260 0.5, night 90 0.1, taps 0', 60000), `the picture of the build: ${await seen()}`);
  if (host === 'web') await page.click('#tap');
  const taps = host === 'web' ? 'taps 1' : 'taps 0';

  const times = [];
  for (let near = 261; near < 271; near++) {
    const saved = mood(`near = ${near - 1}`, `near = ${near}`);
    // A look at the screen of a device takes a second, so the time is up to the answer of the app.
    if (host === 'android' && !(await until(() => log.split('the app has them').length > near - 260, 20000))) break;
    const ms = Date.now() - saved;
    if (!(await has(`day ${near} 0.5, night 90 0.1, ${taps}`))) break;
    times.push(host === 'android' ? ms : Date.now() - saved);
    await new Promise((r) => setTimeout(r, 200));
  }
  check(times.length === 10 && builds() === 1, `ten changed numbers, no build: ${await seen()}`);
  const own = [...log.matchAll(/assets with no build in (\d+) ms/g)].map((m) => Number(m[1]));
  console.log(`live mood ${host}: from the save to ${host === 'android' ? 'the app' : 'the text'} ${times.toSorted((a, b) => a - b).join(' ')} ms, in boink ${own.join(' ')} ms, load ${loadavg()[0].toFixed(0)}`);

  mood('blue = 0.5', 'blue = 5');
  const told = /scenery\/moods\.toml:3:1[\s\S]{0,60}`blue` is 5\. It is from 0 to 1, a share\./;
  check((await until(() => told.test(log), 20000)) && builds() === 1, 'a wrong number is an error with its file, line and allowed values, and no build');
  check((await until(async () => told.test(await report()), 5000)) && (await has(`day 270 0.5, night 90 0.1, ${taps}`)), 'the app shows it and keeps the last picture');
  mood('blue = 5', 'blue = 0.6');
  check((await has(`day 270 0.6, night 90 0.1, ${taps}`)) && builds() === 1, 'the right number needs no build');
  if (host === 'web') check(await until(async () => !(await report()), 5000), 'and the report goes');

  if (host === 'web') await page.reload();
  if (host === 'android') adb('shell', 'am force-stop dev.boink.host; sleep 1; am start -W -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -n dev.boink.host/.MainActivity');
  if (host === 'web' || host === 'android') check(await has('day 270 0.6, night 90 0.1, taps 0', 60000), `the app starts again with the newest numbers: ${await seen()}`);

  const old = builds();
  mood('[picture.night]', '[picture.dark]');
  edit('Sky.roc', 'Scenery.night', 'Scenery.dark');
  check((await until(() => builds() > old, 300000)) && (await has('day 270 0.6', 60000)), 'the new name of a picture is a build');
  let last = builds();
  mood('[picture.dark]', '[picture.dim]');
  check(await until(() => /build \d+ failed/.test(log), 300000), 'a changed name alone is a build, and roc finds the old name in the app');
  edit('Sky.roc', 'Scenery.dark', 'Scenery.dim');
  check(await until(() => builds() >= last + 2, 300000), 'and the app with the new name builds');

  edit('Sky.roc', 'built = rows_of(Scenery.rows) ?? []', 'built = rows_of(if (Scenery.rows == "") "" else Scenery.rows) ?? []');
  last = builds();
  check(await until(() => builds() === last + 1, 300000), 'the change of Sky.roc builds');
  mood('near = 270', 'near = 280');
  check((await until(() => builds() === last + 2, 300000)) && log.includes('a build, because the app has `Scenery.rows` at 2 places') && (await has('day 280', 60000)), 'a second use of the value needs a build, and a line says so');
} catch (e) {
  check(false, String(e));
} finally {
  await browser?.close();
  dev.kill('SIGTERM');
  if (host === 'android') {
    await new Promise((r) => dev.on('exit', r));
    writeFileSync(`${app}.log`, log);
    adb('uninstall', 'dev.boink.host');
  }
}
writeFileSync(`${app}.log`, log);
if (fails) console.log(`The log: ${app}.log`);
process.exit(fails ? 1 : 0);
