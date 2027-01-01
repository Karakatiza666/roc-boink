// The lines of a turn of game_lines_app.roc that changes nothing on the page reach the console in
// that turn, not at the next change of the page. Run by lines_run.sh:
//   node game_lines_web.mjs <www dir> <app.wasm>
import path from 'node:path';
import { check, clock, done, open, until } from './game_page.mjs';

const [www, wasm] = process.argv.slice(2, 4).map((f) => path.resolve(f));
const files = (name) => (name === '/' ? path.join(www, 'index.html') : name === '/app.wasm' ? wasm : /^\/[a-z-]+\.js$/.test(name) ? path.join(www, name.slice(1)) : null);
const t = await open(files, { init: [clock] });
let lines = 0;
t.page.on('console', (m) => (lines += m.text().includes('a turn')));
check(await until(async () => (await t.frames(1), lines > 0)), 'the game turns');
const before = lines;
await t.frames(30);
check(lines - before >= 30, `each turn writes its line at once (${lines - before} of 30)`);
await t.close();
done();
