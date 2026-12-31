// The search: node search-test.mjs, after a build (build.mjs runs it). The rules of the ranking on a
// small index, then queries of readers on the index of the site with the page that they should get.
import { readFileSync } from 'node:fs';
import { CLOSE, OPEN, prepare, search, wordsOf } from './www/search-match.js';
import { indexFile } from './searchindex.mjs';

let faults = 0;
let cases = 0;
const equal = (name, got, wanted) => {
  cases++;
  if (JSON.stringify(got) === JSON.stringify(wanted)) return;
  faults++;
  console.error(`search-test: ${name}\n  wanted ${JSON.stringify(wanted)}\n  got    ${JSON.stringify(got)}`);
};

// ---- the rules ----

// A page of one section, its start.
const page = (path, title, text = '', group = 'All platforms') => [path, group, title, [['', '', text]]];
const paths = (index, query) => search(prepare(index, ''), query).map((h) => h.href);

equal('the words of a query', wordsOf('  Static   EXPORT '), ['static', 'export']);
equal('names of code', wordsOf('{#each} ctx.focus!() "bind:value" Build.roc. <boink:key>'), ['{#each', 'ctx.focus!', 'bind:value', 'build.roc', '<boink:key>']);
equal('punctuation alone', wordsOf(' . ? "'), []);
equal('an empty query', paths([page('/a', 'A', 'text')], '   '), []);
equal('an empty index', paths([], 'a'), []);
equal('a word that is nowhere', paths([page('/a', 'Each', 'text')], 'each zebra'), []);
equal('each word somewhere', paths([page('/a', 'Each', 'keys'), page('/b', 'Each', 'rows')], 'each keys'), ['/a']);
equal(
  'title, then heading, then text',
  paths([page('/text', 'A', 'loads'), ['/heading', 'All platforms', 'A', [['x', 'Loads', 'y']]], page('/title', 'Loads')], 'loads'),
  ['/title', '/heading#x', '/text'],
);
equal('whole word, then prefix, then inside', paths([page('/in', 'A', 'preset'), page('/whole', 'A', 'a set of'), page('/prefix', 'A', 'settle')], 'set'), ['/whole', '/prefix', '/in']);
equal('a part of a name with _ is a word', paths([page('/in', 'A', 'oninputs'), page('/part', 'A', 'on_input_latest')], 'input'), ['/part', '/in']);
equal('a sigil has no word before it', paths([page('/a', '{#each ...}'), page('/b', 'Teach')], '{#each}'), ['/a']);
equal('a title that ends with : covers its names', paths([page('/value', 'A', 'bind:value'), page('/bind', 'bind:', 'bind:value')], 'bind:value'), ['/bind', '/value']);
equal('the group counts', paths([page('/web', 'Routing', 'x', 'Web'), page('/dvui', 'Routing', 'x', 'DVUI')], 'dvui routing'), ['/dvui']);
const twins = prepare([page('/web', 'Dev mode', 'x', 'Web'), page('/dvui', 'Dev mode', 'x', 'DVUI')], '');
equal('the platform of the reader comes first', [search(twins, 'dev mode', 'dvui')[0].href, search(twins, 'dev mode', 'web')[0].href], ['/dvui', '/web']);
const shared = prepare([page('/boink', 'Dev', 'x'), page('/web', 'Developing', 'x', 'Web')], '');
equal('a shared page is no page of another platform', search(shared, 'dev', 'web')[0].href, '/boink');
const partly = [page('/other', 'Dev', 'x', 'DVUI'), page('/some', 'Dev', 'x', 'Web, Blitz'), page('/all', 'Dev', 'x')];
const some = prepare(partly, '');
equal('a page of some platforms, for a reader of one', search(some, 'dev', 'blitz').map((r) => r.href), ['/some', '/all', '/other']);
equal('and of another', search(some, 'dev', 'macos').map((r) => r.href), ['/all', '/some', '/other']);
equal('a platform finds the pages that name it', paths(partly, 'dev blitz'), ['/some']);
equal('a section needs a word of its own', paths([['/a', 'All platforms', 'Forms', [['', '', 'x'], ['s', 'Submit', 'y']]]], 'forms'), ['/a']);
equal('a tie: the docs before the tutorial', paths([page('/t', 'Each', 'x', 'Tutorial: Basics'), page('/d', 'Each', 'x')], 'each'), ['/d', '/t']);
const many = (n) => Array.from({ length: n }, (_, i) => [`h${i}`, 'Cache', 'x']);
equal('three results of a page', paths([['/a', 'All platforms', 'A', many(5)]], 'cache').length, 3);
equal('twenty results', paths(Array.from({ length: 30 }, (_, i) => page(`/${i}`, 'Cache')), 'cache').length, 20);
equal('the base and the anchor', search(prepare([['/', 'All platforms', 'Overview', [['part', 'Cache', '']]]], '/base'), 'cache')[0].href, '/base/#part');

const bare = (text) => text.replaceAll(OPEN, '[').replaceAll(CLOSE, ']');
const hit = (text, query) => search(prepare([page('/a', 'A', text)], ''), query)[0];
equal('the marks of a short text', bare(hit('Keys and monkeys', 'key').text), '[Key]s and mon[key]s');
equal('marks that overlap are one', bare(hit('abcd', 'abc bcd').text), '[abcd]');
equal('one letter is marked at the start of a word', bare(hit('a banana', 'a').text), '[a] banana');
const long = bare(hit(`${'before '.repeat(40)}needle ${'after '.repeat(40)}`, 'needle').text);
equal('a long text is cut around the match', [long.startsWith('… before'), long.includes('[needle]'), long.endsWith('after …'), long.length < 175], [true, true, true, true]);
equal('the match of a title is marked', bare(search(prepare([page('/a', 'Loads')], ''), 'load')[0].title), '[Load]s');

// ---- the site ----

const base = '';
const index = JSON.parse(readFileSync(new URL(`dist/${indexFile}`, import.meta.url), 'utf8'));
const site = prepare(index, base);
// A query and the page that answers it: the first result, or one of the first three.
const queries = [
  ['{#each}', 1, '/docs/boink/each'],
  ['each', 3, '/docs/boink/each'],
  ['bind:value', 1, '/docs/boink/bind'],
  ['ctx.focus!', 3, '/docs/boink/ctx'],
  ['Build.roc', 3, '/tutorial/web/build-roc'],
  ['<boink:effect>', 1, '/docs/boink/boink-effect'],
  ['boink:port', 1, '/docs/web/boink-port'],
  ['port_send!', 1, '/docs/web/boink-port'],
  ['{@render}', 1, '/docs/boink/render-view'],
  ['class:', 1, '/docs/boink/class'],
  ['if', 3, '/docs/boink/if'],
  ['routing', 3, '/docs/boink/routing'],
  ['static export', 1, '/docs/web/static-export'],
  ['server rendering', 3, '/docs/web/ssr'],
  ['deploy github pages', 1, '/docs/web/deploy'],
  ['http', 1, '/docs/boink/http'],
  ['derived values', 1, '/docs/boink/derived-values'],
  ['bindable props', 1, '/docs/boink/bindable-props'],
  ['lazy list', 3, '/tutorial/basics/lazy-lists'],
  ['list edits', 3, '/docs/boink/list-edits'],
  ['reducer', 3, '/docs/boink/reducers'],
  ['shared state', 1, '/docs/boink/shared-state'],
  ['gpu', 3, '/docs/boink/gpu'],
  ['markdown', 3, '/docs/boink/plugins'],
  ['form valid', 1, '/docs/boink/forms'],
  ['ios simulator', 1, '/docs/mobile/ios-simulator'],
  ['android device', 1, '/docs/mobile/android-device'],
  ['mobile tabs', 3, '/docs/mobile/tabs'],
  ['dialog', 3, '/docs/blitz/dialogs'],
  ['install', 3, '/docs/web/getting-started'],
  ['dvui layout', 1, '/docs/dvui/layout'],
  ['Chart.js', 1, '/docs/web/javascript-components'],
  ['shoelace', 3, '/docs/web/javascript-components'],
  ['web component', 1, '/docs/web/javascript-components'],
];
for (const [query, within, wanted] of queries) {
  const top = search(site, query).slice(0, within).map((h) => h.href.split('#')[0]);
  equal(`"${query}" in the first ${within}: ${wanted}, after ${top.join(', ') || 'nothing'}`, top.includes(wanted), true);
}

const labels = new Map(index.map(([path, group]) => [path, group]));
equal('the labels of shared pages', ['each', 'style', 'class', 'boink-window'].map((slug) => labels.get(`/docs/boink/${slug}`)), ['All platforms', 'Web, Blitz', 'Web, Blitz, DVUI', 'Web, Blitz, DVUI, MacOS']);
for (const platform of ['web', 'blitz', 'dvui', 'macos', 'mobile']) {
  for (const [query, slug] of [['install', 'getting-started'], ['dev mode', 'dev-mode']]) {
    equal(`"${query}" for a reader of ${platform}`, search(site, query, platform)[0].href.split('#')[0], `/docs/${platform}/${slug}`);
  }
}

console.log(`search-test: ${cases} cases, ${faults} faults`);
process.exit(faults ? 1 : 0);
