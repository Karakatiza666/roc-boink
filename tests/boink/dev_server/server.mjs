// Starts dev.mjs with an empty build directory, as `boink dev` does, and asks for pages before
// the first build ends. Usage: node server.mjs <dev.mjs> <work dir>. Exit 1 on a failed check.
import { spawn } from 'node:child_process';
import { mkdir, rm, writeFile } from 'node:fs/promises';
import net from 'node:net';
import path from 'node:path';

const [script, work] = process.argv.slice(2);
await rm(work, { recursive: true, force: true });
await mkdir(path.join(work, 'www'), { recursive: true });
const port = await new Promise((done) => {
  const s = net.createServer().listen(0, '127.0.0.1', () => {
    const { port } = s.address();
    s.close(() => done(port));
  });
});
const server = spawn(process.execPath, [script, port, path.join(work, 'www'), path.join(work, 'out')], { stdio: ['pipe', 'pipe', 'inherit'] });
await new Promise((done) => server.stdout.once('data', done));

let fails = 0;
function check(ok, what) {
  console.log(`${ok ? 'PASS' : 'FAIL'} dev_server: ${what}`);
  if (!ok) fails++;
}
const get = async (p) => {
  try {
    const r = await fetch(`http://127.0.0.1:${port}${p}`, { signal: AbortSignal.timeout(10000) });
    return { status: r.status, text: await r.text() };
  } catch (e) {
    return { status: 0, text: e.message };
  }
};
const building = (r) => r.status === 200 && r.text.includes('boink dev: building') && r.text.includes('/__boink/dev.js?build=0');

for (const p of ['/', '/index.html', '/about']) {
  const r = await get(p);
  check(building(r), `before the first build, ${p} is the "building" page (${r.status})`);
}
let r = await get('/_boink/app.wasm');
check(r.status === 404, `before the first build, app.wasm is 404 (${r.status})`);
for (const p of ['/%E0', '/a%', '//']) {
  r = await get(p);
  check(r.status === 400, `${p} is 400 (${r.status})`);
}
server.stdin.write(`${JSON.stringify({ type: 'fail', text: 'no' })}\n`);
r = await get('/');
check(building(r), `after a failed first build, / is the "building" page (${r.status})`);
await mkdir(path.join(work, 'out', 'site'), { recursive: true });
await writeFile(path.join(work, 'out', 'site', 'index.html'), '<body><div id="app"></div></body>');
server.stdin.write(`${JSON.stringify({ type: 'reload', build: 2 })}\n`);
// The message and the request travel by different pipes: wait for the server to have the message.
for (let i = 0; i < 100; i++) {
  r = await get('/');
  if (r.text.includes('build=2')) break;
  await new Promise((done) => setTimeout(done, 20));
}
check(r.status === 200 && r.text.includes('id="app"') && r.text.includes('/__boink/dev.js?build=2'), `after a good build, / is the shell (${r.status})`);
check(server.exitCode === null, 'the server still runs');
server.stdin.end();
process.exit(fails ? 1 : 0);
