// Shiki with the TextMate grammars of the editors (editors/vscode/syntaxes). The theme of a normal
// use gives a colour to each scope; this one gives a kind, and app.css has the colours of the kinds
// for both themes, so a switch of the theme needs no new render.
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { createHighlighter } from 'shiki';

const kinds = { k: '#000001', m: '#000002', t: '#000003', v: '#000004', c: '#000005' };
const plain = '#000000';
// Later rules and longer scopes win.
const rules = {
  m: ['punctuation', 'keyword.operator', 'entity.name.tag', 'entity.other.attribute-name', 'entity.name.function.event'],
  '': ['meta.embedded.expression', 'meta.embedded.block', 'variable', 'entity.name.function'],
  k: ['keyword', 'keyword.control', 'storage', 'punctuation.section.embedded', 'punctuation.definition.block'],
  t: ['entity.name.type', 'support.type', 'support.class', 'entity.name.tag.component', 'entity.other.attribute-name.directive', 'keyword.other.directive', 'meta.attribute.directive entity.name.function', 'meta.attribute.directive punctuation.separator.namespace'],
  v: ['string', 'constant.numeric', 'punctuation.definition.string'],
  c: ['comment', 'punctuation.definition.comment'],
};

// The function that gives the runs of a block, in the form of Tokens.roc.
export async function highlighter(root) {
  const grammar = (name) => JSON.parse(readFileSync(path.join(root, `editors/vscode/syntaxes/${name}.tmLanguage.json`), 'utf8'));
  const shiki = await createHighlighter({
    langs: ['css', 'javascript', { ...grammar('roc'), name: 'roc' }, { ...grammar('boink'), name: 'boink' }],
    themes: [{ name: 'kinds', type: 'light', fg: plain, bg: '#ffffff', settings: Object.entries(rules).map(([k, scope]) => ({ scope, settings: { foreground: kinds[k] ?? plain } })) }],
  });
  const kindOf = Object.fromEntries(Object.entries(kinds).map(([k, c]) => [c, k]));
  return (lang, code) => {
    const runs = [];
    const put = (kind, text) => {
      const n = Buffer.byteLength(text);
      // Space has no colour: it goes with what is before it.
      const last = runs.at(-1);
      if (last && (last.kind === kind || !text.trim())) last.n += n;
      else runs.push({ kind, n });
    };
    shiki.codeToTokensBase(code, { lang, theme: 'kinds' }).forEach((line, i) => {
      if (i) put('', '\n');
      for (const t of line) put(kindOf[t.color?.toLowerCase()] ?? '', t.content);
    });
    return runs.map((r) => `${r.n}${r.kind}`).join(' ');
  };
}
