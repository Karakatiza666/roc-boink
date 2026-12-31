// A line/character scanner of .boink templates for document symbols and folding ranges.
// It knows: <script> and <style> blocks (raw text), HTML comments, elements, Roc holes `{...}`
// (balanced braces, string literals), and blocks `{#name ...}` ... `{:...}` ... `{/name}`.
// It never throws on malformed input: unclosed things are closed at the end of the text.

export interface Pos {
  line: number;
  character: number;
}
export interface Range {
  start: Pos;
  end: Pos;
}
export type SymKind = "script" | "style" | "function" | "value" | "type" | "snippet" | "block";
export interface Sym {
  name: string;
  detail: string;
  kind: SymKind;
  range: Range;
  selection: Range;
  children: Sym[];
}
export interface Fold {
  start: number;
  end: number;
  kind?: "comment" | "region";
}
export interface ScanResult {
  symbols: Sym[];
  folds: Fold[];
}

const VOID = new Set([
  "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr",
]);

class Lines {
  private starts: number[] = [0];
  constructor(text: string) {
    for (let i = 0; i < text.length; i++) if (text.charCodeAt(i) === 10) this.starts.push(i + 1);
  }
  pos(off: number): Pos {
    let lo = 0;
    let hi = this.starts.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (this.starts[mid] <= off) lo = mid;
      else hi = mid - 1;
    }
    return { line: lo, character: off - this.starts[lo] };
  }
}

/** The offset just after the `}` that closes the `{` at `open` (or text.length). */
function closeBrace(text: string, open: number): number {
  let depth = 0;
  for (let i = open; i < text.length; i++) {
    const c = text[i];
    if (c === '"' || c === "'") {
      i = skipString(text, i);
      continue;
    }
    if (c === "#" && text[i - 1] !== "{" && depth > 0 && /\s/.test(text[i - 1] ?? " ")) {
      // A Roc line comment inside a hole.
      const nl = text.indexOf("\n", i);
      i = nl < 0 ? text.length : nl;
      continue;
    }
    if (c === "{") depth++;
    else if (c === "}") {
      depth--;
      if (depth === 0) return i + 1;
    }
  }
  return text.length;
}

function skipString(text: string, i: number): number {
  const q = text[i];
  const triple = q === '"' && text.startsWith('"""', i);
  if (triple) {
    const e = text.indexOf('"""', i + 3);
    return e < 0 ? text.length : e + 2;
  }
  for (let j = i + 1; j < text.length; j++) {
    if (text[j] === "\\") j++;
    else if (text[j] === q || text[j] === "\n") return j;
  }
  return text.length;
}

/** The offset just after the `>` that ends the tag starting at `lt`. */
function tagEnd(text: string, lt: number): number {
  for (let i = lt + 1; i < text.length; i++) {
    const c = text[i];
    if (c === '"' || c === "'") {
      const e = text.indexOf(c, i + 1);
      i = e < 0 ? text.length : e;
    } else if (c === "{") i = closeBrace(text, i) - 1;
    else if (c === ">") return i + 1;
  }
  return text.length;
}

interface Open {
  el: boolean;
  name: string;
  start: number;
  sym?: Sym;
}

/** A load line, `name = |args| cache.at(key).from(body)` (docs/LOAD_DESIGN.md 2.1). */
function isLoad(def: string): boolean {
  const m = /^[a-z_]\w*!?\s*=\s*(?:\|([^|]*)\|\s*)?([a-z_]\w*)(?:\.[a-z_]\w*)*\.at\(/.exec(def);
  if (!m || !def.includes(".from(")) return false;
  // A cache that is a parameter is plain Roc.
  return !(m[1] ?? "").split(",").some((a) => a.trim() === m[2]);
}

/** Top-level definitions of the Roc code of a script block (`body` starts at `bodyOff`). */
function scriptDefs(text: string, bodyOff: number, bodyEnd: number, L: Lines): Sym[] {
  const out: Sym[] = [];
  const byName = new Map<string, Sym>();
  const re = /^(?:([a-z_][A-Za-z0-9_]*!?)|([A-Z][A-Za-z0-9_]*)(?:\([^)\n]*\))?)[ \t]*(:=|::|:|=)(?![=>])(.*)$/gm;
  let body = text.slice(bodyOff, bodyEnd);
  // The indentation of an indented script goes to the end of the line before, so offsets stay (boink's `outdent`).
  const indent = /\n([ \t]*)[^\s#]/.exec(body)?.[1];
  if (indent) body = body.replaceAll("\n" + indent, indent + "\n");
  // Column-0 lines: the end of each definition is the line before the next one.
  const tops: number[] = [];
  for (const m of body.matchAll(/^\S/gm)) tops.push(m.index!);
  const lineEndBefore = (o: number) => {
    const next = tops.find((t) => t > o);
    let e = next === undefined ? body.length : next;
    while (e > o && /\s/.test(body[e - 1])) e--;
    return e;
  };
  let last: Sym | undefined;
  for (const m of body.matchAll(re)) {
    const at = m.index!;
    const lineStartIsBodyStart = at === 0 && bodyOff > 0 && text[bodyOff - 1] !== "\n";
    if (lineStartIsBodyStart) continue; // text right after `<script ...>` on the tag's line
    const name = m[1] ?? m[2];
    const op = m[3];
    const rest = m[4].trim();
    const isType = m[2] !== undefined;
    const load = !isType && op === "=" && isLoad(body.slice(at, lineEndBefore(at)));
    const kind: SymKind = load
      ? "value"
      : isType
      ? "type"
      : (op === ":" && /->|=>/.test(rest)) || (op === "=" && /^\|/.test(rest))
        ? "function"
        : "value";
    const nameStart = L.pos(bodyOff + at);
    const nameEnd = L.pos(bodyOff + at + name.length);
    const range = { start: nameStart, end: L.pos(bodyOff + lineEndBefore(at)) };
    const prev = byName.get(name);
    if (prev && !isType && prev === last) {
      // `name : T` followed by `name = ...`: one symbol.
      prev.range = { start: prev.range.start, end: range.end };
      if (kind === "function") prev.kind = "function";
      continue;
    }
    const sym: Sym = {
      name,
      detail: load ? "load" : op === ":" || op === "::" ? rest : isType ? `${op} ${rest}` : "",
      kind,
      range,
      selection: { start: nameStart, end: nameEnd },
      children: [],
    };
    byName.set(name, sym);
    out.push(sym);
    last = sym;
  }
  return out;
}

export function scan(text: string): ScanResult {
  const L = new Lines(text);
  const symbols: Sym[] = [];
  const folds: Fold[] = [];
  const stack: Open[] = [];
  const addFold = (start: number, end: number, kind?: Fold["kind"]) => {
    const s = L.pos(start).line;
    let e = L.pos(end).line;
    // Keep the closing line visible when it holds only the closer.
    if (e > s && /^\s*$/.test(text.slice(text.lastIndexOf("\n", end - 1) + 1, end).replace(/<\/[^>]*>$|\{\/[^}]*\}$|-->$/, ""))) e--;
    if (e > s) folds.push({ start: s, end: e, kind });
  };
  const parentSyms = () => {
    for (let i = stack.length - 1; i >= 0; i--) if (stack[i].sym) return stack[i].sym!.children;
    return symbols;
  };
  const close = (idx: number, endOff: number) => {
    while (stack.length > idx) {
      const o = stack.pop()!;
      addFold(o.start, endOff);
      if (o.sym) o.sym.range = { start: o.sym.range.start, end: L.pos(endOff) };
    }
  };

  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (c === "<") {
      if (text.startsWith("<!--", i)) {
        const e = text.indexOf("-->", i + 4);
        const end = e < 0 ? text.length : e + 3;
        addFold(i, end, "comment");
        i = end;
        continue;
      }
      const m = /^<(\/?)([A-Za-z][\w.:-]*)/.exec(text.slice(i, i + 64));
      if (!m) {
        i++;
        continue;
      }
      const name = m[2];
      const lower = name.toLowerCase();
      const te = tagEnd(text, i);
      if (m[1]) {
        const idx = stack.map((o) => o.el && o.name === name).lastIndexOf(true);
        if (idx >= 0) close(idx, te);
        i = te;
        continue;
      }
      if (lower === "script" || lower === "style") {
        const ci = text.toLowerCase().indexOf(`</${lower}`, te);
        const bodyEnd = ci < 0 ? text.length : ci;
        const end = ci < 0 ? text.length : tagEnd(text, ci);
        const tag = text.slice(i, te);
        const word = /\s(public)\b/.exec(tag)?.[1];
        const lang = /\slang\s*=\s*["']?([\w-]+)/.exec(tag)?.[1];
        const sym: Sym = {
          name: lower === "style" ? "style" : word ? `script ${word}` : "script",
          detail: lang ? `lang="${lang}"` : "",
          kind: lower === "style" ? "style" : "script",
          range: { start: L.pos(i), end: L.pos(end) },
          selection: { start: L.pos(i), end: L.pos(i + 1 + name.length) },
          children: lower === "script" && (lang === "roc" || lang === undefined) ? scriptDefs(text, te, bodyEnd, L) : [],
        };
        parentSyms().push(sym);
        addFold(i, end);
        i = end;
        continue;
      }
      const selfClosing = text[te - 2] === "/";
      if (!selfClosing && !VOID.has(lower)) stack.push({ el: true, name, start: i });
      i = te;
      continue;
    }
    if (c === "{") {
      const end = closeBrace(text, i);
      const inner = text.slice(i + 1, end - 1);
      const open = /^#([A-Za-z]\w*)\s*([\s\S]*)$/.exec(inner);
      const shut = /^\/([A-Za-z]\w*)\s*$/.exec(inner);
      const mid = /^:/.test(inner);
      if (open) {
        const [, kw, args] = open;
        const snip = kw === "snippet" ? /^([A-Za-z_]\w*!?)/.exec(args) : null;
        const head = `#${kw}${args.trim() ? " " + args.trim().replace(/\s+/g, " ") : ""}`;
        const sym: Sym = {
          name: snip ? snip[1] : head,
          detail: snip ? args.trim().slice(snip[1].length) : "",
          kind: snip ? "snippet" : "block",
          range: { start: L.pos(i), end: L.pos(end) },
          selection: { start: L.pos(i), end: L.pos(end) },
          children: [],
        };
        parentSyms().push(sym);
        stack.push({ el: false, name: kw, start: i, sym });
      } else if (shut) {
        const idx = stack.map((o) => !o.el && o.name === shut[1]).lastIndexOf(true);
        if (idx >= 0) close(idx, end);
      } else if (mid) {
        // `{:else}`: a fold ends before it and a new one starts at it.
        const top = stack[stack.length - 1];
        if (top && !top.el) {
          addFold(top.start, i);
          top.start = i;
        }
      }
      i = end;
      continue;
    }
    i++;
  }
  close(0, text.length);
  folds.sort((a, b) => a.start - b.start || b.end - a.end);
  return { symbols, folds };
}
