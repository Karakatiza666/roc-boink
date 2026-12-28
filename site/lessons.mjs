// The lessons of the tutorial, from ../tutorial: build.mjs calls it. `tutorial` in Nav.roc has the
// lessons with their directories. The text of a lesson is its README.md, its files are the others in
// the directory. It makes
//
//   content/tutorial/<track>/<slug>.md   the text for the markdown plugin: links of the site, no title, no "Next"
//   LessonText.boink                     the text of each lesson, with its description
//   LessonFiles.boink                    the files of each lesson as a tree and coloured code
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import path from 'node:path';

// The sections of GUIDE.md and RECIPES.md that a page of the docs covers. A link of a lesson goes to
// that page when it is written, and to the section on GitHub before.
const covered = {
  'docs/GUIDE.md': {
    'a-page-and-a-layout': 'boink/routing',
    'a-tree-that-changes': 'boink/snippet',
    'a-view-built-from-data-render-e': 'boink/render-view',
    'effects-boinkeffect': 'boink/boink-effect',
    forms: 'boink/forms',
    guards: 'boink/routing',
    'holding-a-leave-boinkleave': 'boink/boink-leave',
    'images-on-a-phone': 'mobile/elements',
    'javascript-components': 'boink/javascript-components',
    'lazy-lists': 'boink/each',
    'loads-and-the-cache': 'boink/loads',
    'moves-in-a-list-animateflip': 'boink/animate',
    'phone-elements-scroll-switch-slider-and-text-field': 'mobile/controls',
    'reducers-a-write-through-a-script-function': 'boink/reducers',
    routing: 'boink/routing',
    'run-a-phone-app-in-dev-mode': 'mobile/dev-mode',
    'script-blocks-what-is-public': 'boink/boink-files',
    'share-copy-haptics-and-the-app-state-on-a-phone': 'mobile/share',
    'sheets-and-covers': 'mobile/sheets',
    'ship-a-phone-app-to-a-store': 'mobile/store',
    'snippets-typed-parameters-and-recursive-snippets': 'boink/snippet',
    storage: 'boink/storage',
    tabs: 'mobile/tabs',
    'the-markdown-plugin': 'boink/plugins',
    'the-native-stack-on-a-phone': 'mobile/stack',
    'the-site-of-a-web-build': 'web/release',
    'what-a-web-build-writes': 'web/release',
    'writing-lists-edit-statements': 'boink/list-edits',
  },
  'docs/RECIPES.md': {
    '3-ssr-with-hydration': 'web/ssr',
    'deploy-a-site': 'web/deploy',
    'javascript-components': 'boink/javascript-components',
    'markdown-pages': 'boink/plugins',
    'one-html-file': 'web/single-file',
    'release-build-any-static-host': 'web/release',
  },
};

// The lessons of Nav.roc: `{ id, title, dir }`, `dir` from the root of the repository.
export function lessons() {
  const list = readFileSync('Nav.roc', 'utf8').match(/^\ttutorial = \[\n[^]*?^\t\]$/m)[0];
  let track;
  const all = [];
  for (const [, slug, name, title, dir] of list.matchAll(/^\s*(?:\{ )?slug: "([^"]+)"|\("([^"]+)", "([^"]+)", "([^"]+)"\)/gm)) {
    if (slug) track = slug;
    else all.push({ id: `${track}/${name}`, title, dir: `tutorial/${dir}` });
  }
  return all;
}

const escapes = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', '{': '&#123;', '}': '&#125;' };
const escape = (text) => text.replace(/[&<>"{}]/g, (c) => escapes[c]);

// ---- the text ----

// `to` of a link in the README of `lesson`, and the text for it (`null`: as it is).
function link(to, lesson, all, repo, root, written, pages) {
  if (/^([a-z]+:|#)/.test(to)) return [to, null];
  const [file, part] = to.split('#');
  const target = path.posix.join(lesson.dir, file);
  const other = all.find((l) => l.dir === target.replace(/\/(README\.md)?$/, ''));
  if (other) return [`/tutorial/${other.id}`, other.title];
  if (!existsSync(path.join(root, target))) throw new Error(`${lesson.dir}/README.md: nothing is at ${to}`);
  // A page of the docs, by its file: `../../../site/content/dvui/styling.md`.
  const docs = target.match(/^site\/content\/(.+)\.md$/)?.[1];
  if (docs) return [`${docs === 'boink/overview' ? '/' : `/docs/${docs}`}${part ? `#${part}` : ''}`, null];
  const page = covered[target]?.[part];
  if (page && written.includes(page)) return [page === 'boink/overview' ? '/' : `/docs/${page}`, pages.get(page)];
  return [`${repo}/${path.extname(target) ? 'blob' : 'tree'}/master/${target}${part ? `#${part}` : ''}`, null];
}

// A README as a page. The poster has its title and the page has its own "Next".
function textOf(lesson, files, ...rest) {
  const source = readFileSync(path.join(rest[2], lesson.dir, 'README.md'), 'utf8');
  const body = source.replace(/^# .*\n+/, '').replace(/\n+Next: \[[^\n]*\n*$/, '\n').trim();
  const prose = (text) =>
    text
      .replace(/\[([^\]]*)\]\(([^)\s]+)\)/g, (_, words, to) => {
        const [url, title] = link(to, lesson, ...rest);
        // "Templates, 2. List edits" and "GUIDE: Forms": the numbers and the document are not those of the site.
        return `[${title && /^(([^,`]+, )?\d+\. |GUIDE)/.test(words) ? title : words}](${url})`;
      })
      .split(/(`[^`]*`)/)
      .map((s, i) => (i % 2 ? s : s.replace(/[{}]/g, '\\$&')))
      .join('');
  // The READMEs say `html`, so that GitHub gives a template some colour. A part of a script is Roc.
  const text = body.split(/(^```[^]*?^```$)/m).map((s, i) => (i % 2 ? s.replace(/^```html/, /^\s*</m.test(s) || /\{[#@:/]/.test(s) ? '```boink' : '```roc') : prose(s))).join('');
  const first = body.split('\n\n')[0].replace(/\[([^\]]*)\]\([^)]*\)/g, '$1').replace(/[*`]/g, '').replace(/"/g, "'").replace(/\s+/g, ' ');
  let about = '';
  for (const s of first.match(/[^]+?[.?!:](?= |$)|[^]+$/g)) {
    if (about && (about + s).length > 160) break;
    about += s;
  }
  const app = files.find((f) => f.name === 'app.roc');
  const run = app && /platforms\/web\//.test(app.text) ? `\n\n## Run it\n\n\`boink dev app.roc\` in \`${lesson.dir}\`.` : '';
  return `---\ndescription: "${about.replace(/:$/, '.')}"\n---\n\n${text}${run}\n`;
}

// ---- the files ----

const languages = { '.boink': 'boink', '.html': 'boink', '.svg': 'boink', '.roc': 'roc', '.css': 'css', '.js': 'javascript' };
const pictures = ['.png', '.jpg', '.webp', '.ico', '.woff2'];

// The files in the order of the tree: what a reader opens first is first, the entry file is last.
function filesOf(lesson, root) {
  const r = spawnSync('git', ['ls-files', '-z', '-co', '--exclude-standard', '.'], { cwd: path.join(root, lesson.dir), encoding: 'utf8' });
  if (r.status !== 0) throw new Error(`git ls-files in ${lesson.dir}: ${r.stderr}`);
  const rank = (name, dir) => {
    if (dir) return name === 'routes' ? 3 : 5;
    const i = ['Page.boink', 'Layout.boink'].indexOf(name);
    return i >= 0 ? i : name === 'app.roc' ? 7 : name.endsWith('.boink') ? 2 : name.endsWith('.roc') ? 4 : 6;
  };
  const order = (a, b) => {
    const [x, y] = [a.split('/'), b.split('/')];
    const i = x.findIndex((s, n) => s !== y[n]);
    return rank(x[i], i < x.length - 1) - rank(y[i], i < y.length - 1) || (x[i] < y[i] ? -1 : 1);
  };
  return r.stdout
    .split('\0')
    .filter((f) => f && f !== 'README.md' && existsSync(path.join(root, lesson.dir, f)))
    .sort(order)
    .map((name) => ({ name, text: pictures.includes(path.extname(name)) ? null : readFileSync(path.join(root, lesson.dir, name), 'utf8').trimEnd() }));
}

// The code with `<span class="tok-k">`, from the runs of highlight.mjs.
function coloured(file, colour) {
  const lang = languages[path.extname(file.name)];
  if (!lang) return escape(file.text);
  const bytes = Buffer.from(file.text);
  let at = 0;
  return colour(lang, file.text)
    .split(' ')
    .filter(Boolean)
    .map((run) => {
      const [, n, kind] = run.match(/^(\d+)(.*)$/);
      const text = escape(bytes.subarray(at, (at += Number(n))).toString());
      return kind ? `<span class="tok-${kind}">${text}</span>` : text;
    })
    .join('');
}

const idOf = (name) => `file-${name.replace(/[^A-Za-z0-9]+/g, '-')}`;

function tree(files, open, depth = 0) {
  const out = [];
  const seen = new Set();
  for (const f of files) {
    const [first, ...more] = f.path;
    if (seen.has(first)) continue;
    seen.add(first);
    if (more.length) {
      const inside = files.filter((x) => x.path[0] === first).map((x) => ({ ...x, path: x.path.slice(1) }));
      out.push(`<li><span class="block py-2 text-soft mid:py-0">${escape(first)}</span>${tree(inside, open, depth + 1)}</li>`);
    } else if (f.text === null) out.push(`<li class="py-2 text-soft mid:py-0">${escape(first)}</li>`);
    else out.push(`<li><a href="#${idOf(f.name)}" aria-current="${f === open || f.name === open.name}" class="cell block py-2 mid:py-0">${escape(first)}</a></li>`);
  }
  return `<ul class="pl-4">${out.join('')}</ul>`;
}

// `<lesson-files>` is in www/site.js: it changes the file and brings the editor. Without JavaScript all
// files stand under each other and the tree has links to them.
function viewer(lesson, files, colour) {
  const shown = files.filter((f) => f.text !== null);
  const open = shown.find((f) => path.basename(f.name) === 'Page.boink') ?? shown[0];
  const ids = shown.map((f) => idOf(f.name));
  if (new Set(ids).size !== ids.length) throw new Error(`${lesson.dir}: two files have one id`);
  const pane = (f) => {
    const lines = f.text.split('\n').map((_, i) => i + 1).join('\n');
    return `<section id="${idOf(f.name)}" data-name="${escape(f.name)}"${f === open ? ' data-open=""' : ''} class="not-data-open:hidden noscript:block! noscript:not-first:mt-8 wide:data-open:flex wide:data-open:min-h-0 wide:data-open:flex-col"><h2 class="mb-2 pr-6 text-small font-bold wrap-anywhere">${escape(f.name)}</h2><div data-source="" class="code scroll-x relative flex items-start overflow-x-auto font-mono text-small wide:min-h-0 wide:overflow-y-auto" tabindex="0" role="group" aria-label="Source of ${escape(f.name)}"><pre aria-hidden="true" class="sticky left-0 w-(--numbers) shrink-0 bg-panel pr-(--air) text-right text-(--syn-mark) select-none">${lines}</pre><pre class="grow"><code>${coloured(f, colour)}</code></pre></div></section>`;
  };
  // From 1360px the files stand beside the text and stay in view: the panel is at most as high as the
  // window, and the tree and the code scroll in it.
  return `<section aria-label="Files of the lesson" class="wide:sticky wide:top-6"><lesson-files class="grid grid-cols-[minmax(0,1fr)] bg-panel [--air:18px] [--numbers:38px] mid:grid-cols-[calc(3*var(--p)-var(--g))_minmax(0,1fr)] mid:[--air:28px] mid:[--numbers:48px] wide:max-h-[calc(100dvh-48px)] wide:grid-cols-[calc(2*var(--p)-var(--g))_minmax(0,1fr)] wide:grid-rows-[minmax(0,1fr)]"><nav aria-label="Files" class="border-b-2 border-bg px-6 py-2.5 text-small mid:border-b-0 mid:pt-[18px] mid:pr-2 mid:pb-6 scroll-x wide:min-h-0 wide:overflow-y-auto"><p class="text-soft">${escape(path.basename(lesson.dir))}</p>${tree(files.map((f) => ({ ...f, path: f.name.split('/') })), open)}</nav><div class="scroll-x min-w-0 py-[18px] pl-6 mid:min-h-[658px] mid:border-l-2 mid:border-bg mid:pr-6 mid:pb-6 mid:pl-[22px] wide:flex wide:min-h-[min(658px,100dvh-48px)] wide:flex-col wide:overflow-y-auto wide:noscript:block">${shown.map(pane).join('')}</div></lesson-files></section>`;
}

// ---- all of it ----

// The elements of the docs (`Md*.boink`) on the columns of a lesson: a heading is a label in the first
// column, text stands beside it, code and tables take both. From 1360px a lesson with files has one column.
const article = [
  '[&_article]:grid [&_article]:grid-cols-[minmax(0,1fr)] [&_article]:content-start [&_article]:gap-x-(--g) [&_article]:gap-y-4',
  'mid:[&_article]:grid-cols-[calc(var(--p)-var(--g))_minmax(0,1fr)] mid:[&_article]:gap-y-6 mid:[&_article]:border-t mid:[&_article]:border-rule mid:[&_article]:pt-[7px]',
  '[&_h2]:m-0 [&_h2]:border-0 [&_h2]:p-0 [&_h2]:text-body [&_h2]:tracking-normal mid:[&_h2]:col-[1]',
  'mid:[&_article>:not(h2,div)]:col-[2] mid:[&_article>div]:col-[1/-1]',
  '[&_:is(p,li)_code]:whitespace-normal [&_:is(p,li)_code]:wrap-anywhere',
  // Beside the files the column is narrow: a heading stands over its text, and the text takes it all.
  'wide:group-has-[lesson-files]/lesson:[&_article]:grid-cols-[minmax(0,1fr)] wide:group-has-[lesson-files]/lesson:[&_article>*]:col-[1]! wide:group-has-[lesson-files]/lesson:[&_h2]:-mb-3',
].join(' ');

// `written`: the ids of the pages of the docs that have a file. Gives the texts, for the colours of their samples.
export function makeLessons({ root, repo, write, colour, written }) {
  const all = lessons();
  const pages = new Map();
  let group;
  for (const [, slug, page, title] of readFileSync('Nav.roc', 'utf8').matchAll(/^\t\t\tslug: "([^"]+)"|\("([^"]+)", "([^"]+)"\)/gm)) slug ? (group = slug) : pages.set(`${group}/${page}`, title);
  for (const page of Object.values(covered).flatMap(Object.values)) if (!pages.has(page)) throw new Error(`lessons.mjs: Nav.roc has no page ${page}`);
  const texts = all.map((lesson) => {
    if (!existsSync(path.join(root, lesson.dir, 'README.md'))) throw new Error(`Nav.roc: ${lesson.dir} has no README.md`);
    const files = filesOf(lesson, root);
    const file = `content/tutorial/${lesson.id}.md`;
    const text = textOf(lesson, files, all, repo, root, written, pages);
    mkdirSync(path.dirname(file), { recursive: true });
    write(file, text);
    const module = `tutorial/${lesson.id}`.replace(/(?:^|[/-])(.)/g, (_, c) => c.toUpperCase());
    return { ...lesson, files, file, text, module };
  });
  for (const f of readdirSync('content/tutorial', { recursive: true })) {
    if (f.endsWith('.md') && !texts.some((t) => t.file === `content/tutorial/${f}`)) rmSync(`content/tutorial/${f}`);
  }
  write('LessonText.boink', `<script lang="roc" component>
# The text of a lesson. Made by lessons.mjs from the README.md of each.
${texts.map((t) => `import ${t.module}\n`).join('')}
Props : { lesson : Str }
</script>

<div class="${article}">{#match lesson}
${texts.map((t) => `	{:case "${t.id}"}<div><boink:head><meta name="description" content={${t.module}.meta.description} /></boink:head><${t.module} /></div>\n`).join('')}	{:case _}<p>No such lesson</p>
{/match}</div>
`);
  write('LessonFiles.boink', `<script lang="roc" component>
# The files of a lesson, as a tree and coloured code. Made by lessons.mjs.
Props : { lesson : Str }
</script>

<div class="h-full">{#match lesson}
${texts.filter((t) => t.files.length).map((t) => `	{:case "${t.id}"}${viewer(t, t.files, colour)}\n`).join('')}	{:case _}<p></p>
{/match}</div>
`);
  return texts;
}
