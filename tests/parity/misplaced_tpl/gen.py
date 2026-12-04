# XS1d: writes Cases.boink (the template route of tests/parity/specs/misplaced_tpl.scm), one
# branch per case, each case in six places: plain, each item, if, await pending, await
# settled, snippet. Run from the repository root:
#   python3 tests/parity/misplaced_tpl/gen.py tests/parity/misplaced_tpl/Cases.boink
import sys
CASES = {
    "a": '<table><span id="t-P"A>H</span></table>',
    "b1": '<table>XH<tr><td id="t-P"A>c</td></tr></table>',
    "b2": '<table><tr>XH<td id="t-P"A>c</td></tr></table>',
    "d": '<div><tr id="t-P"A><td>H</td></tr></div>',
    "e": '<div><td id="t-P"A>H</td></div>',
    "g": '<p><p id="t-P"A>H</p></p>',
    "h": '<a><a id="t-P"A>H</a></a>',
    "j": '<p><div id="t-P"A>H</div></p>',
    "k": '<div><table>X</table><i>i</i><b id="t-P"A>H</b></div>',
}
BUMP = '{|_| { c = c.concat("!"); s = s.concat("?"); rows = rows.map(|r| { ..r, s: r.s.concat("?") }) }}'

def moved(k, p, hole, act=""):
    return CASES[k].replace("t-P", f"t-{p}").replace("A>", act + ">", 1).replace("H", hole)

def place(k, p, hole="{s}", after="{c}", act=""):
    return f'<div id="r-{p}">{moved(k, p, hole, act)}<b id="after-{p}">{after}</b></div>'

out = ['''<script lang="roc">
# XS1d: the template route of tests/parity/misplaced (written by gen.py; do not edit). Each
# case is mounted in six places: plain, an `{#each}` item, an `{#if}`, the pending and settled
# parts of an `{#await}`, and a `{#snippet}`.
# The cases are misplaced on purpose: boink warns on each of them (MW1: TABLE CONTENT, TABLE PART, IMPLIED END, NESTED ELEMENT).
import core.Ctx
import core.Io

Row : { k : Str, s : Str }

Model : { key : Str, on : Bool, s : Str, c : Str, rows : List(Row) }

keys : List(Str)
keys = ["a", "b1", "b2", "d", "e", "g", "h", "j", "k"]

next_key : Str -> Str
next_key = |k| {
	rest = keys.drop_first(1)
	pairs = keys.map_with_index(|x, i| (x, rest.get(i) ?? x))
	match pairs.find_first(|(x, _)| x == k) {
		Ok((_, n)) => n
		Err(_) => k
	}
}

wait! : Str, Io({}) => Try(Str, [Canceled])
wait! = |k, io| {
	io.sleep!(1)?
	Ok(k)
}
</script>

<script module lang="roc">
init! : Str, Ctx(Model) => Model
init! = |_args, _ctx| { key: "a", on: Bool.True, s: "S", c: "C", rows: [{ k: "r", s: "S" }] }
</script>
''']
for k in CASES:
    out.append(f'{{#snippet case_{k}(x, y)}}\n\t{place(k, "fn", "{x}", "{y}")}\n{{/snippet}}\n')
out.append('<div id="root">')
out.append(f'\t<button id="go" onclick={BUMP}>go</button>')
out.append('\t<button id="next" onclick={|_| key = next_key(key)}>next</button>')
out.append('\t<p id="key">{key}</p>')
for n, k in enumerate(CASES):
    head = f'{{#if key == "{k}"}}' if n == 0 else f'{{:else if key == "{k}"}}'
    out.append(f'\t{head}')
    out.append('\t\t<div id="case">')
    out.append(f'\t\t\t<div id="r-plain">{moved(k, "plain", "{s}", " onclick=" + BUMP)}<b id="after-plain">{{c}}</b></div>')
    out.append(f'\t\t\t{{#each rows as r (r.k)}}{place(k, "each", "{r.s}", "{r.s}")}{{/each}}')
    out.append(f'\t\t\t{{#if on}}{place(k, "if")}{{/if}}')
    out.append(f'\t\t\t{{#await |io| wait!(key, io)}}{place(k, "pend")}{{:then v}}{place(k, "await")}{{/await}}')
    out.append(f'\t\t\t{{@render case_{k}(s, c)}}')
    out.append('\t\t</div>')
out.append('\t{/if}')
out.append('</div>')
open(sys.argv[1], "w").write("\n".join(out) + "\n")
