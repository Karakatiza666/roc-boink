// The JS of Words.roc. Plain JavaScript: no npm package, and no browser API that core has.
export function count(text) {
  const words = text.split(/\s+/).filter((w) => w.length > 0).length;
  return { words, chars: [...text].length };
}
