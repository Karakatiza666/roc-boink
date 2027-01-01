// The `boink` samples of the pages compile: node samples.mjs [content/boink/each.md ...]. Each block becomes an
// app in .samples/ and `boink check` reads it. A sample with a <script> is a whole file. Another one
// has its model and its imports in a comment before the block, which the page does not show:
//
//   <!-- with
//   Model : { count : I64 }
//   -->
//
// A sample may import another file of its page: a `boink` or `roc` block with the name `Card.boink` or
// `Prices.roc`, or a `js` block with the name `Chart.js`. A component is checked with the sample that imports it.
// The `js` block of an effect module (`Notes.js` beside `Notes.roc`) comes with its `roc` block.
//
// `<!-- not checked: why -->` leaves a block out. A sample is for the platform of the page's group (the
// web for `boink`); `<!-- with dvui` or `<!-- with macos` before it names another one. Runs beside each
// other have directories of their own in .samples/.
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const site = path.dirname(fileURLToPath(import.meta.url));
const root = path.dirname(site);
process.chdir(site);
const boink = process.env.BOINK ?? path.join(root, 'zig-out/bin/boink');
const roc = process.env.ROC ?? path.join(root, 'tools/roc/roc');
const files = process.argv.length > 2 ? process.argv.slice(2) : readdirSync('content', { recursive: true }).filter((f) => f.endsWith('.md') && !f.startsWith('tutorial/')).map((f) => `content/${f}`);

// The `app.roc` of a sample: the header of an app of the repository, then the lines that name `Sample`.
const headers = {
  boink: 'site/app.roc',
  web: 'site/app.roc',
  blitz: 'tutorial/blitz/01-first-window/app.roc',
  dvui: 'examples/dvui/counter/app.roc',
  macos: 'examples/macos/counter/app.roc',
  mobile: 'tutorial/phone/01-first-app/app.roc',
};
// The element around a part of a file; a `<window>` has none, nor do windows in a block (`{#each}`).
const around = { dvui: 'column', macos: 'vstack', mobile: 'column' };
const work = `.samples/${process.pid}`;
const appOf = (group) => {
  const from = path.join(root, headers[group]);
  const header = readFileSync(from, 'utf8').match(/^app [^]*?^}\n/m)[0];
  return `${header.replace(/"(\.\.?\/[^"]*)"/g, (_, to) => `"${path.relative(path.join(site, work, 'x'), path.resolve(path.dirname(from), to))}"`)}
import core.App
import core.View
import core.Ctx
import core.Template
import Sample

Model : Sample.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |args, ctx| Sample.init!(args, ctx)

view : View(Model)
view = Sample.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Sample.ops
`;
};
const jobs = [];
let bad = 0;
let left = 0;
for (const file of files) {
  const text = readFileSync(file, 'utf8');
  let n = 0;
  // The blocks with a file name, and which of them a sample uses.
  const named = [...text.matchAll(/^```(?:boink|roc|js) ((?:\w+\/)*)([A-Z]\w*)\.(boink|roc|js)\n([^]*?)\n```$/gm)].map(([, sub, base, ext, code]) => ({ module: sub + base, name: `${sub}${base}.${ext}`, code }));
  const used = new Set();
  const components = [];
  const place = (dir, code) => {
    for (const [, module] of code.matchAll(/^\s*import (?:\/(?=\w))?((?:\w+\/)*[A-Z]\w*)/gm)) {
      const f = named.find((x) => x.module === module);
      if (!f || existsSync(`${dir}/${f.name}`)) continue;
      used.add(f.name);
      mkdirSync(path.dirname(`${dir}/${f.name}`), { recursive: true });
      writeFileSync(`${dir}/${f.name}`, `${f.code}\n`);
      place(dir, f.code);
      // The JavaScript of an effect module is beside its Roc file, and no import names it.
      const js = named.find((x) => x.name === `${module}.js`);
      if (f.name.endsWith('.roc') && js && !existsSync(`${dir}/${js.name}`)) {
        used.add(js.name);
        writeFileSync(`${dir}/${js.name}`, `${js.code}\n`);
      }
    }
  };
  for (const m of text.matchAll(/(?:<!-- (with(?: \w+)?\n|not checked)([^]*?)-->\n+)?^```boink\b.*\n([^]*?)\n```$/gm)) {
    const [, kind, context, code] = m;
    const line = text.slice(0, m.index + m[0].indexOf('```')).split('\n').length;
    const at = `${file}:${line}`;
    if (kind === 'not checked') { left++; continue; }
    const component = /^<script\b[^>]*\bcomponent\b/m.test(code);
    if (component) { components.push({ at, name: m[0].slice(m[0].indexOf('```')).match(/^```boink (\S+)/)?.[1] }); continue; }
    if (!code.includes('<script') && !kind) { bad++; console.error(`samples: ${at} needs \`<!-- with ... -->\` with its Model before it`); continue; }
    const group = kind?.trim().split(' ')[1] ?? file.split('/').at(-2);
    if (!headers[group]) { bad++; console.error(`samples: ${at}: no platform "${group}"`); continue; }
    const dir = `${work}/${file.slice(0, -3).replaceAll('/', '-')}-${++n}`;
    mkdirSync(dir, { recursive: true });
    writeFileSync(`${dir}/app.roc`, appOf(group));
    writeFileSync(`${dir}/Sample.boink`, code.includes('<script') ? code : `<script lang="roc">\nimport core.Ctx\n${context}\ninit! : Str, Ctx(Model) => Model\ninit! = |_args, _ctx| {\n\tcrash "a sample"\n}\n</script>\n\n${wrap(group, code)}\n`);
    place(dir, `${context}\n${code}`);
    jobs.push({ at, dir });
  }
  for (const c of components) if (!used.has(c.name)) { bad++; console.error(`samples: ${c.at}: no sample of the page imports this component`); }
}
const total = jobs.length;
function wrap(group, code) {
  const tag = around[group] ?? 'div';
  return /^\s*(\{#[^}]*\}\s*)*<window\b/.test(code) ? code : `<${tag}>\n${code}\n</${tag}>`;
}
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
await Promise.all([next(), next(), next()]);
console.log(`samples: ${total} checked, ${left} left out, ${bad} faults`);
if (!bad) rmSync(work, { recursive: true, force: true });
process.exit(bad ? 1 : 0);
