// The matching and ranking of the search, with no DOM: search.js calls it in the browser,
// search-test.mjs in Node. The index is that of searchindex.mjs.

const MOST_RESULTS = 20;
const MOST_OF_A_PAGE = 3;
// The score of one word of the query by where it stands, and how: [inside a word, prefix, whole].
const TITLE = [45, 80, 100];
const HEADING = [30, 55, 70];
const BODY = [6, 12, 16];
// What the page and its group add to a section that is not the start of the page.
const TITLE_OF_SECTION = 22;
const GROUP = 15;
const PLATFORMS = ['Web', 'Blitz', 'DVUI', 'MacOS', 'Mobile'];
// What a page that the reader's platform does not have loses. It is more than what the text adds among
// pages of one title (the phrase 15, its first word 5), so the reader's own "Dev mode" comes first.
const OTHER_PLATFORM = 21;
// The part of the text around a match, in characters.
const BEFORE = 45;
const TEXT = 150;
// Around a match, in what search.js gets.
export const OPEN = '\u0002';
export const CLOSE = '\u0003';

const isWord = (c) => c !== undefined && /[\p{L}\p{N}]/u.test(c);

/** The words of a query. A name of code is one word: `{#each}` is found in `{#each todos}` too. */
export const wordsOf = (query) =>
  query
    .toLowerCase()
    .split(/\s+/)
    .map((w) => w.replace(/^["']+|["',.?!]+$/g, ''))
    .map((w) => (/^\{[#@:/]/.test(w) ? w.replace(/\}$/, '') : w.replace(/(?<=.)\(\)$/, '')))
    .filter(Boolean);

// How `word` stands at `at`: 2 whole, 1 the start of a word, 0 inside one. An end of `word` that is
// no letter, as in `{#each` or `bind:`, has no word to be inside of.
function kindAt(text, word, at) {
  if (isWord(text[at - 1]) && isWord(word[0])) return 0;
  return isWord(text[at + word.length]) && isWord(word.at(-1)) ? 1 : 2;
}

// The best kind of `word` in `text` and where it first is so: `[kind, at]`, or `[-1, -1]`.
function find(text, word) {
  let best = -1;
  let where = -1;
  for (let at = text.indexOf(word); at >= 0 && best < 2; at = text.indexOf(word, at + 1)) {
    const kind = kindAt(text, word, at);
    if (kind > best) [best, where] = [kind, at];
  }
  return [best, where];
}

const score = (weights, kind) => (kind < 0 ? 0 : weights[kind]);

// The platforms that a group names, in lower case: `[]` for all platforms and for the tutorial.
const platformsOf = (group) => group.split(', ').filter((name) => PLATFORMS.includes(name)).map((name) => name.toLowerCase());

/** The index as the list of its sections. `base` is the path of the site with no `/` at its end. */
export function prepare(index, base) {
  // A tie goes to the docs before the tutorial, and in each to the order of the groups here. A page of some
  // platforms, "Web, Blitz", is a shared page.
  const groups = ['All platforms', ...PLATFORMS, 'Tutorial: Basics', 'Tutorial: Web', 'Tutorial: Blitz', 'Tutorial: DVUI', 'Tutorial: MacOS', 'Tutorial: Mobile'];
  return index.flatMap(([path, group, title, sections]) =>
    sections.map(([id, heading, text]) => ({
      path,
      href: `${base}${path}${id ? `#${id}` : ''}`,
      group,
      title,
      heading,
      text,
      start: id === '',
      platforms: platformsOf(group),
      order: Math.max(0, groups.indexOf(group)),
      low: { group: group.toLowerCase(), title: title.toLowerCase(), heading: heading.toLowerCase(), text: text.toLowerCase() },
    })),
  );
}

// The score of a section, or 0 when a word is nowhere. A section that is not the start of its page
// needs a word in its heading or text: a match of the title alone is the start of the page.
function rank(section, words, phrase) {
  const { low, start } = section;
  let total = 0;
  let own = start;
  for (const word of words) {
    let [title] = find(low.title, word);
    // `bind:value` is what the page "bind:" is about.
    if (title < 0 && low.title.endsWith(':') && word.startsWith(low.title)) title = 1;
    const [heading] = find(low.heading, word);
    const [text] = find(low.text, word);
    const best = Math.max(
      start ? score(TITLE, title) : title < 0 ? 0 : TITLE_OF_SECTION + title,
      score(HEADING, heading),
      score(BODY, text),
      find(low.group, word)[0] < 0 ? 0 : GROUP,
    );
    if (!best) return 0;
    total += best;
    own ||= heading >= 0 || text >= 0;
  }
  if (!own) return 0;
  // The query as it is typed: a title or a heading that is it, or has it.
  const name = start ? low.title : low.heading;
  if (name === phrase || name.replace(/[<>{}#@:.]/g, '').trim() === phrase) total += start ? 60 : 20;
  else if (start && find(name, phrase)[0] === 2 && name.startsWith(phrase)) total += 30;
  else if (words.length > 1 && name.includes(phrase)) total += start ? 40 : 25;
  if (words.length > 1 && low.text.includes(phrase)) total += 15;
  // Among equal matches, the section that says the first word more often.
  return total + Math.min(low.text.split(words[0]).length - 1, 5);
}

// `text` with `OPEN` and `CLOSE` around each place of a word.
function marked(text, words) {
  const low = text.toLowerCase();
  const ranges = [];
  for (const word of words) {
    for (let at = low.indexOf(word); at >= 0; at = low.indexOf(word, at + word.length)) {
      // One letter is marked where a word starts with it only.
      if (word.length > 1 || kindAt(low, word, at) > 0) ranges.push([at, at + word.length]);
    }
  }
  ranges.sort((a, b) => a[0] - b[0]);
  let out = '';
  let done = 0;
  for (let i = 0; i < ranges.length; i++) {
    let [from, to] = ranges[i];
    while (ranges[i + 1]?.[0] <= to) to = Math.max(to, ranges[++i][1]);
    out += text.slice(done, from) + OPEN + text.slice(from, to) + CLOSE;
    done = to;
  }
  return out + text.slice(done);
}

// The part of the text of a section around the best match, else its start.
function excerpt({ text, low }, words, phrase) {
  let at = low.text.indexOf(phrase);
  for (const word of [...words].sort((a, b) => b.length - a.length)) {
    if (at >= 0) break;
    at = find(low.text, word)[1];
  }
  let from = Math.max(0, at - BEFORE);
  if (from) from = text.indexOf(' ', from) + 1 || from;
  if (from > at && at >= 0) from = at;
  let to = from + TEXT;
  if (to < text.length) to = Math.max(text.lastIndexOf(' ', to), at + phrase.length, from + 1);
  return `${from ? '… ' : ''}${marked(text.slice(from, to), words)}${to < text.length ? ' …' : ''}`;
}

/** The sections of `sections` (of `prepare`) for `query`, the best first. `chosen` is the name of the platform of the reader, in lower case. */
export function search(sections, query, chosen = '') {
  const words = wordsOf(query);
  if (!words.length) return [];
  const phrase = words.join(' ');
  const hits = [];
  for (const section of sections) {
    const points = rank(section, words, phrase);
    const isOther = chosen !== '' && section.platforms.length > 0 && !section.platforms.includes(chosen);
    if (points) hits.push({ section, points: points - (isOther ? OTHER_PLATFORM : 0) });
  }
  hits.sort((a, b) => b.points - a.points || a.section.order - b.section.order || a.section.title.length - b.section.title.length);
  const of = new Map();
  const best = [];
  for (const { section } of hits) {
    const n = of.get(section.path) ?? 0;
    if (n === MOST_OF_A_PAGE) continue;
    of.set(section.path, n + 1);
    best.push({
      href: section.href,
      group: section.group,
      title: marked(section.title, words),
      heading: marked(section.heading, words),
      text: excerpt(section, words, phrase),
    });
    if (best.length === MOST_RESULTS) break;
  }
  return best;
}
