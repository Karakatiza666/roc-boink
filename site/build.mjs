// The build of the site: node build.mjs [--prepare | --dev] [--live] (README.md).
//
// It makes the files that boink reads (`--prepare` stops there, `--dev` goes on with
// `boink dev`), then runs `boink check`, `boink build` and check.mjs. A file is written only when its text changes, so that roc's cache stays good.
//
//   Written.roc, Docs.boink   from the `.md` files: content/boink/each.md is `boink/each`
//   content/tutorial/, LessonText.boink, LessonFiles.boink   the lessons of ../tutorial (lessons.mjs)
//   www/editor.js             CodeMirror for the files of a lesson, from editor.mjs
//   tokens.txt                the colours of the code samples, from Shiki (Tokens.roc reads it)
//   www/index.html            shell.html with the base path of Site.roc
//   icons.css                 the icons that the components use (icons.mjs)
//   www/app.css, www/fonts/   Tailwind, and the two font families from npm
//
// After `boink build`, redirects.mjs writes the pages of the old addresses, and searchindex.mjs writes the index of the search from the built pages.
import { spawn, spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';
import { highlighter } from './highlight.mjs';
import { iconLicence, iconStyles } from './icons.mjs';
import { makeLessons } from './lessons.mjs';
import { pagesOn, platformNames } from './nav.mjs';
import { writeRedirects } from './redirects.mjs';
import { writeIndex } from './searchindex.mjs';

const site = path.dirname(fileURLToPath(import.meta.url));
const root = path.dirname(site);
process.chdir(site);
const args = process.argv.slice(2);

const read = (f) => readFileSync(f, 'utf8');
const write = (f, text) => {
  if (!existsSync(f) || read(f) !== text) writeFileSync(f, text);
};
const run = (cmd, argv, env = {}) => {
  const r = spawnSync(cmd, argv, { stdio: 'inherit', env: { ...process.env, ...env } });
  if (r.error) console.error(r.error.message);
  if (r.status !== 0) process.exit(r.status || 1);
};

// ---- the pages ----

const groups = ['boink', ...platformNames().keys()];
// An id in `without` of Nav.roc that is no shared page stops the build here, not after the compile.
for (const slug of platformNames().keys()) pagesOn(slug);
const pages = readdirSync('content', { recursive: true })
  .filter((f) => f.endsWith('.md') && !f.startsWith('tutorial/'))
  .sort()
  .map((name) => {
    const file = `content/${name}`;
    const id = name.slice(0, -3);
    const [group, slug, ...more] = id.split('/');
    if (!groups.includes(group) || !/^[a-z0-9]+(-[a-z0-9]+)*$/.test(slug ?? '') || more.length) throw new Error(`${file}: the path of a page is its group and its slug, as content/boink/each.md`);
    // The module that the option `folder` of Build.roc gives the file.
    const module = id.replace(/(?:^|[/-])(.)/g, (_, c) => c.toUpperCase());
    const text = read(file);
    return { file, module, text, id, live: /^Binds :/m.test(text) };
  });

write('Written.roc', `## The pages that are written. Made by build.mjs from the \`.md\` files.
Written :: {}.{
	pages : List({ id : Str, file : Str })
	pages = [
${pages.map((p) => `\t\t{ id: "${p.id}", file: "${p.file}" },\n`).join('')}	]
}
`);

write('Docs.boink', `<script lang="roc" component>
# The document of a page, in its frame. Made by build.mjs from the \`.md\` files.
import Article
import Demo
${pages.map((p) => `import ${p.module}\n`).join('')}
Props : { page : Str }
Binds : { demo : Demo.State }
</script>

{#match page}
${pages.map((p) => `	{:case "${p.id}"}<Article headings={${p.module}.headings.keep_if(|h| h.level == 2)} about={${p.module}.meta.description}><${p.module}${p.live ? ' bind:demo={demo}' : ''} /></Article>\n`).join('')}	{:case _}<p>No such page</p>
{/match}
`);

// ---- the colours of the code samples ----

const colour = await highlighter(root);
const entries = new Set();
const repo = read('Site.roc').match(/^\trepo = "(.*)"$/m)[1];
const lessons = makeLessons({ root, repo, write, colour, written: pages.map((p) => p.id) });
for (const p of [...pages, ...lessons]) {
  for (const [, lang, code] of p.text.matchAll(/^```(roc|boink)\b.*\n([\s\S]*?)\n```$/gm)) {
    entries.add(`\u0001${lang}\u0002${code}\u0002${colour(lang, code)}\u0002\n`);
  }
}
write('tokens.txt', [...entries].join(''));

// ---- the shell, the styles and the fonts ----

const base = read('Site.roc').match(/^\tbase = "(.*)"$/m)[1];
write('www/index.html', read('shell.html').replaceAll('{base}', base));
mkdirSync('www/fonts', { recursive: true });
const fonts = {
  'archivo.woff2': 'archivo/files/archivo-latin-wdth-normal.woff2',
  'archivo-italic.woff2': 'archivo/files/archivo-latin-wght-italic.woff2',
  'archivo-LICENSE.txt': 'archivo/LICENSE',
  'geist-mono.woff2': 'geist-mono/files/geist-mono-latin-wght-normal.woff2',
  'geist-mono-LICENSE.txt': 'geist-mono/LICENSE',
};
for (const [to, from] of Object.entries(fonts)) copyFileSync(`node_modules/@fontsource-variable/${from}`, `www/fonts/${to}`);
write('icons.css', iconStyles());
write('www/icons-LICENSE.txt', iconLicence());
run('node_modules/.bin/tailwindcss', ['--input', 'app.css', '--output', 'www/app.css', '--minify']);
await build({ entryPoints: ['editor.mjs'], outfile: 'www/editor.js', bundle: true, minify: true, format: 'esm', target: 'es2022', legalComments: 'eof', logLevel: 'warning' });
if (args.includes('--prepare')) process.exit(0);

// ---- the site ----

const boink = process.env.BOINK ?? path.join(root, 'zig-out/bin/boink');
const roc = process.env.ROC ?? path.join(root, 'tools/roc/roc');
if (args.includes('--dev')) {
  const dev = spawn(boink, ['dev', `--roc=${roc}`, ...args.filter((a) => a !== '--dev'), 'app.roc'], { stdio: 'inherit' });
  // Ctrl+C reaches boink too, which ends by itself: wait for it.
  process.on('SIGINT', () => {});
  process.on('SIGTERM', () => dev.kill('SIGTERM'));
  await new Promise((done) => {
    dev.on('error', (e) => {
      console.error(e.message);
      process.exit(1);
    });
    dev.on('exit', done);
  });
  process.exit(dev.exitCode ?? 0);
}
// `build` compiles only what a browser and the export run; `check` compiles each template whole.
run(boink, ['check', `--roc=${roc}`, 'app.roc']);
run(boink, ['build', `--roc=${roc}`, ...args, 'app.roc']);
writeRedirects();
writeIndex();
run(process.execPath, ['check.mjs']);
run(process.execPath, ['search-test.mjs']);
