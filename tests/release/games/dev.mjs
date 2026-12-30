// The game of the README of rocconstein under `boink dev`, in headless Chromium:
//   node tests/release/games/dev.mjs FOLDER LOG
// FOLDER: the game. LOG: the output of `boink dev`, which runs. The files are as before at the end.
//
// | Change | Expected |
// | --- | --- |
// | a coin gets the place of the ball, in Yard.rocl | no build. The same page goes on, and the ball takes the coin |
// | the speed of the ball, in Coins.roc | a build. The game goes on with its count of coins |
import { readFileSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { gamePage } from './page.mjs';

const [folder, log] = process.argv.slice(2);
let fails = 0;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'} boink dev: ${what}`);
  if (!ok) fails++;
};
const said = async (pattern) => {
  for (let tries = 0; tries < 900; tries++, await new Promise((r) => setTimeout(r, 200))) if (pattern.test(readFileSync(log, 'utf8'))) return true;
  return false;
};
// Saves the file with `to` in place of `from`, and gives a function that brings the old text back.
const change = (name, from, to) => {
  const file = path.join(folder, name);
  const old = readFileSync(file, 'utf8');
  if (!old.includes(from)) throw new Error(`${name} has no ${from}`);
  writeFileSync(file, old.replace(from, to));
  return () => writeFileSync(file, old);
};

if (!(await said(/build 1 (ok|failed)/)) || !/build 1 ok/.test(readFileSync(log, 'utf8'))) {
  check(false, 'the first build');
  process.exit(1);
}
const url = readFileSync(log, 'utf8').match(/http:\/\/\S+/)[0];
const { browser, page, errors, text } = await gamePage(90_000);
await page.goto(url);
check(await text('coins: 0'), 'the game is ready');
await page.evaluate(() => (window.same = true));
const same = () => page.evaluate(() => window.same === true);

const level = change('Yard.rocl', 'coin.at(0, 0.4, -1)', 'coin.at(0, 0.4, -4)');
const taken = await text('coins: 1');
check(taken && (await same()) && !/build 2 /.test(readFileSync(log, 'utf8')), 'a new number in the level is in the running game, with no build');
check(await said(/values with no build in \d+ ms/), 'its log says so');

const code = change('Coins.roc', 'way.x * 5', 'way.x * 6');
check((await said(/build 2 (ok|failed)/)) && /build 2 ok/.test(readFileSync(log, 'utf8')), 'a change of the code makes a build');
await page.waitForFunction(() => !window.same, null, { timeout: 60_000 }).catch(() => {});
check(await text('coins: 1'), `the game goes on after the build: ${await page.evaluate(() => document.body.innerText)}`);
check(errors.length === 0, `no error on the page: ${errors.join(' | ') || 'none'}`);
await browser.close();
code();
level();
process.exit(fails ? 1 : 0);
