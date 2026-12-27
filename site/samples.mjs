// The `boink` samples of the pages compile: node samples.mjs [content/boink/each.md ...]. Each block becomes an
// app in .samples/ and `boink check` reads it. A sample with a <script> is a whole file. Another one
// has its model and its imports in a comment before the block, which the page does not show:
//
//   <!-- with
//   Model : { count : I64 }
//   -->
//
// `<!-- not checked: why -->` leaves a block out.
import { spawn } from 'node:child_process';
import { mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const site = path.dirname(fileURLToPath(import.meta.url));
const root = path.dirname(site);
process.chdir(site);
const boink = process.env.BOINK ?? path.join(root, 'zig-out/bin/boink');
const roc = process.env.ROC ?? path.join(root, 'tools/roc/roc');
const files = process.argv.length > 2 ? process.argv.slice(2) : readdirSync('content', { recursive: true }).filter((f) => f.endsWith('.md')).map((f) => `content/${f}`);

const app = readFileSync('app.roc', 'utf8')
  .replaceAll('"../', '"../../../')
  .replace(/\bRoutes\b/g, 'Sample');
rmSync('.samples', { recursive: true, force: true });
const jobs = [];
let bad = 0;
let left = 0;
for (const file of files) {
  const text = readFileSync(file, 'utf8');
  let n = 0;
  for (const m of text.matchAll(/(?:<!-- (with\n|not checked)([^]*?)-->\n+)?^```boink\b.*\n([^]*?)\n```$/gm)) {
    const [, kind, context, code] = m;
    const line = text.slice(0, m.index + m[0].indexOf('```')).split('\n').length;
    const at = `${file}:${line}`;
    if (kind === 'not checked') { left++; continue; }
    if (!code.includes('<script') && !kind) { bad++; console.error(`samples: ${at} needs \`<!-- with ... -->\` with its Model before it`); continue; }
    const dir = `.samples/${file.slice(0, -3).replaceAll('/', '-')}-${++n}`;
    mkdirSync(dir, { recursive: true });
    writeFileSync(`${dir}/app.roc`, app);
    writeFileSync(`${dir}/Sample.boink`, code.includes('<script') ? code : `<script lang="roc">\nimport core.Ctx\n${context}\ninit! : Str, Ctx(Model) => Model\ninit! = |_args, _ctx| {\n\tcrash "a sample"\n}\n</script>\n\n<div>\n${code}\n</div>\n`);
    jobs.push({ at, dir });
  }
}
const total = jobs.length;
const next = async () => {
  for (let j; (j = jobs.shift()); ) {
    const out = [];
    const code = await new Promise((done) => {
      const p = spawn(boink, ['check', `--roc=${roc}`, `${j.dir}/app.roc`]);
      for (const s of [p.stdout, p.stderr]) s.on('data', (d) => out.push(d));
      p.on('close', done);
      p.on('error', (e) => (out.push(e.message), done(1)));
    });
    if (code !== 0) bad++, console.error(`samples: ${j.at} does not compile (${j.dir}):\n${Buffer.concat(out)}`);
  }
};
await Promise.all([next(), next(), next(), next()]);
console.log(`samples: ${total} checked, ${left} left out, ${bad} faults`);
if (!bad) rmSync('.samples', { recursive: true, force: true });
process.exit(bad ? 1 : 0);
