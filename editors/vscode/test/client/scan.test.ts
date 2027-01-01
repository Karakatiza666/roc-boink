import { test } from "node:test";
import assert from "node:assert/strict";
import { Sym, scan } from "../../src/scan";

const T = `<script lang="roc">
import core.Ctx
import Card

Model : { n : U64, rows : List(Str) }

Row := { id : U64 }

inc : U64 -> U64
inc = |n|
    n + 1

limit = 10
</script>

<script public lang="roc">
init! : Str, Ctx(Model) => Model
init! = |_flags, _ctx| { n: 0, rows: [] }
</script>

<main>
	<ul>
		{#each rows as row}
			<li>{row}</li>
		{:else}
			<li>none</li>
		{/each}
	</ul>
	{#if n > 0}
		{#snippet footer(x)}
			<b>{x}</b>
		{/snippet}
	{/if}
	<!-- a
	comment -->
	<br>
	<input value={"}"} />
</main>

<style>
main { color: red; }
</style>
`;

const outline = (s: Sym[]): unknown => s.map((x) => (x.children.length ? [x.name, x.kind, outline(x.children)] : [x.name, x.kind]));

test("symbols: script definitions, blocks, snippets, style", () => {
  const { symbols } = scan(T);
  assert.deepEqual(outline(symbols), [
    ["script", "script", [["Model", "type"], ["Row", "type"], ["inc", "function"], ["limit", "value"]]],
    ["script public", "script", [["init!", "function"]]],
    ["#each rows as row", "block"],
    ["#if n > 0", "block", [["footer", "snippet"]]],
    ["style", "style"],
  ]);
  const inc = symbols[0].children[2];
  assert.deepEqual([inc.range.start.line, inc.range.end.line], [8, 10]);
  assert.equal(inc.detail, "U64 -> U64");
  assert.deepEqual(inc.selection, { start: { line: 8, character: 0 }, end: { line: 8, character: 3 } });
  const each = symbols[2];
  assert.deepEqual([each.range.start.line, each.range.end.line], [22, 26]);
  assert.equal(symbols[3].children[0].detail, "(x)");
});

test("folding: scripts, elements, blocks with :else, comments", () => {
  const f = scan(T).folds.map((x) => [x.start, x.end, x.kind ?? ""]);
  assert.deepEqual(f, [
    [0, 12, ""], // <script>
    [15, 17, ""], // <script public>
    [20, 36, ""], // <main>
    [21, 26, ""], // <ul>
    [22, 23, ""], // {#each} .. before {:else}
    [24, 25, ""], // {:else} .. before {/each}
    [28, 31, ""], // {#if}
    [29, 30, ""], // {#snippet}
    [33, 34, "comment"],
    [39, 40, ""], // <style>
  ]);
});

test("inline blocks and malformed input do not fold or throw", () => {
  const r = scan(`<p>{#each xs as x}<b>{x}</b>{/each}</p>\n{#if a}\n<div>\n{x`);
  assert.deepEqual(r.symbols.map((s) => s.name), ["#each xs as x", "#if a"]);
  assert.deepEqual(r.folds.map((x) => [x.start, x.end]), [[1, 3], [2, 3]]);
  for (const s of ["", "<", "{", "<script", "<script lang=\"roc\">\nx = 1", "{#}", "{/each}", "</div>"]) scan(s);
});

test("the definition on the script tag's line and indented lines are not symbols", () => {
  const r = scan(`<script lang="roc">a = 1\nc : Str\nc = "x"\n  b = 2\n</script>`);
  assert.deepEqual(r.symbols[0].children.map((s) => [s.name, s.kind, s.detail]), [["c", "value", "Str"]]);
});

test("the definitions of an indented script are symbols, at their places", () => {
  const r = scan(`<script lang="roc">\n\t# a note\n\tBinds : {\n\t\tn : I64,\n\t}\n\n\tf = |x|\n\t\tx\n</script>`);
  assert.deepEqual(outline(r.symbols[0].children), [["Binds", "type"], ["f", "function"]]);
  assert.deepEqual(r.symbols[0].children[1].range, { start: { line: 6, character: 1 }, end: { line: 7, character: 3 } });
});

test("symbols: `<script public>` is named as written", () => {
  const { symbols } = scan(`<script lang="roc">\na = 1\n</script>\n<script public lang="roc">\nb = 2\n</script>`);
  assert.deepEqual(outline(symbols), [
    ["script", "script", [["a", "value"]]],
    ["script public", "script", [["b", "value"]]],
  ]);
});

test("symbols: a load line is named as a load", () => {
  const { symbols } = scan(`<script lang="roc">
user = users.at(user_id).from(Api.get_user!)
member = |id| users.at(id).from(Api.get_user!)
team = root.teams.at({}).from(
    |_, io| Api.get_team!(io),
)
first = |users, id| users.at(id)
count = |m| m.users.at(1).from
</script>`);
  assert.deepEqual(
    symbols[0].children.map((c) => [c.name, c.kind, c.detail]),
    [
      ["user", "value", "load"],
      ["member", "value", "load"],
      ["team", "value", "load"],
      ["first", "function", ""],
      ["count", "function", ""],
    ],
  );
});
