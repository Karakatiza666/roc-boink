# Boink: handler bodies as Roc blocks

> Note (0.0.8): `<script module>` in this document is `<script public>` now, and the names that boink reads (`init!` and others) can stand in `<script>`. See [SCRIPT_MODULE_DESIGN.md](SCRIPT_MODULE_DESIGN.md).

Status: design, 2026-11-26; R1 built 2026-11-27 (boink 0.16.0, section 9). It answers the user's question of 2026-11-26 on handler bodies ("I actually thought we could put any expression in the handler ... why we have to parse that manually") and sets the final form of plan row V2m in `docs/BOINK_CONSOLIDATE.md`. Step prefix: R.

Evidence labels: [source] read at path:line; [measured] run here (capped `roc check` / `roc build` probes in `.tmp/probe_hb/`); [inferred] reasoning, not checked.

## 1. Recommendation

| # | Decision |
|---|---|
| 1 | A handler body is a **Roc block**. Every Roc statement and control-flow form is allowed as Roc writes it: `if`/`else if`/`else`, `match` with guards, `for`, `while`, local `name = e`, `var $x`, `dbg`, `expect`, effect calls. Boink does not parse any of them |
| 2 | Boink keeps exactly the forms Roc lacks, as **leaves**: a write `path = e` (path rooted at a model field, an `{#each}` item, or `model`), `drop(x)`, `select`. Their surface syntax does not change: `count = count + 1`, `todo.done = v` stay |
| 3 | Lowering: the act body becomes `{ var $boink_m = m; <the user's block with each leaf replaced by a reassignment of $boink_m>; $boink_m }`. Roc threads the model through the control flow; boink no longer renders `if`, `boink_m1`, `boink_c` or `else m` |
| 4 | Write sets stay precompiled: the static set is the union of the leaves; V's arms become **leaf runs** (a maximal run of leaves in one brace group), found from tokens, not from knowing which construct opened the group. `match` branches, loop bodies and `else if` chains get arm sets with no construct-specific code. The E2b engine and the `#b`/`#` op tokens do not change |
| 5 | Statement separator: newline, as in Roc. `;` is accepted for one-line attributes and turned into a newline by boink (Roc rejects `;`, [measured]) |
| 6 | Not taken: linking the Roc compiler's Zig parser (2.3, option b). It does not parse boink's write leaves, its API moves every week, and it needs a source pin beside the binary pin. It stays a later option for the free-name scan only |

V2m under this recommendation: **no `match` statement is added to boink's grammar.** V2m is replaced by step R1 (section 5): the body is a Roc block, so `match`, `for` and the rest work in one change, and V2 numbers leaf runs in place of `if` arms. The calc gate of V2m (the keydown as a `match` gives the V3cp `if`-chain counts) stays as R1's gate.

## 2. Why handler bodies are hand-parsed today

### 2.1 The structural reasons, checked

The handler grammar is TEMPLATES_DESIGN 4.5 [source] `docs/TEMPLATES_DESIGN.md:199-243`; the parser is `parseStmts`/`parseStmt` [source] `zig/boink/src/gen.zig:892-933`, the statement type `Stmt` [source] `gen.zig:356-363`, the lowering `renderStmts`/`renderStmt` [source] `gen.zig:2241-2347`.

| # | Reason | Needs boink to understand the body, or only the leaves? |
|---|---|---|
| 1 | **The body is not Roc.** `count = count + 1` is a write of the model; in Roc it is a duplicate definition and a self-reference error. `todo.done = v` is a Roc parse error ("I found = here"), and `;` is a malformed token [measured, `.tmp/probe_hb/a.roc`, `c.roc`, first `b.roc`]. So the body cannot be handed to Roc as it is, and no Roc parser accepts it | Leaves only: three leaf shapes (`path =`, `drop(`, `select`) and the `;` separator are what Roc lacks |
| 2 | **Model threading.** Statement `n` must see the writes of statements `1..n-1`, and both arms of an `if` must give a model. Boink renders this by hand: `boink_m1 = { s1 }`, `if c s1 else m`, a prelude per statement that binds names from the current model name `mv` [source] `gen.zig:2241-2269`, `:2311-2343` | This is the one reason that truly needs the control-flow skeleton, **because the lowering is pure record threading**. With a Roc `var` holding the model, Roc does the threading and the reason goes away (3.4). This is the root of "finicky": every Roc form boink wants in a handler needs its own threading rule |
| 3 | Static write sets (`writeSet`, `written`, labels, H1 masks, the L3 `.writes` check stays on L3 code) [source] `gen.zig:2046`, `:2350` | Leaves only: the union over every write leaf, wherever it is. Both `if` arms are already unioned today |
| 4 | Edit statements (W5: `xs = xs.append(e)` reports `append 1`) and their rule "every write of `xs` is an edit" [source] `gen.zig:2480` (`editForm`), `:2544` (`renderEdit`); TEMPLATES_DESIGN 4.5 edit table | Leaves only: the shape is one leaf; the rule is over all leaves. A report runs where its leaf runs, so a loop reports each edit it makes, which is correct |
| 5 | `drop(x)`, `select`: act on the `{#each}` place, no Roc value [source] `gen.zig:2290-2303` | Leaves only. They lower to `$boink_m = boink_drop_K($boink_m, env, d)` |
| 6 | Effect detection (`name!` makes a `Ctx` handler) [source] `gen.zig:930`, `needsCtx` `:1061` | Tokens only (`lex.Tok.effect`). An effect call is an ordinary Roc statement |
| 7 | Write mode (5.6) and drop self (5.11) | Leaves only: "every write is `xs = xs.op(..)`", "only `drop(x)` of the innermost item, also under `if`" are predicates over the leaves |
| 8 | V per-arm write sets (BOINK_RUN_WRITES 3.1) | Needs to know where a run of writes starts, not what construct it is in: the first leaf of each run of leaves in a brace group gets the report line (3.3). Today V defines arms through `if` only, which is why `match` is unlabelled (BOINK_RUN_WRITES 13.3) |
| 9 | 2f fused update (two field writes of one item as one update, BOINK_RUN_WRITES 12.7) | Adjacent leaves in one run: leaf-level |
| 10 | Rules that keep writes in place (no closure captures `m`, the written name is not bound in the prelude, 5.8) | Per leaf: the prelude of a leaf is hoisted right before it. The `var` form must be measured (risk R-1) |
| 11 | Label scopes | None: a template handler has no label scope around it (5.11 row "Write set of a handler") |
| 12 | LSP hover, `boink explain` | Leaf and run positions. Hover on a leaf shows its write; a run line shows its arm set. Binders inside the body (`match` pattern names, locals) come from the lexer's binder scan, which exists (5.3) |
| 13 | Names in expressions (4.4): bind free model names before the copied text | Already a token scan with binder scoping, including `match` arm patterns and block locals [source] `zig/boink/src/lex.zig:283-445` (`freeUses`) |

The boink session's reasons 1 to 5 (coordinator note of 2026-11-26) are rows 3, 4, 5, 2, 6 here; all hold. Its reason 6 is right: only the skeleton is parsed and every expression leaf goes to Roc as text with a source map. Its reason 7 is right too (2.3).

**Answer.** Handler bodies are hand-parsed because boink lowers writes by threading an immutable model through the statements itself, so it must know every construct that can contain a write. Only that reason needs the control flow; every other one (write sets, edits, drop/select, effects, modes, V arms, 2f, LSP) needs the leaves and the brace structure. Move the threading to a Roc `var` and the hand parser of control flow can go.

### 2.2 What boink does with Roc today

| Place | What boink does | Where |
|---|---|---|
| Holes `{e}`, attribute values, `{#if}` / `{:else if}` conditions, `{#each}` sources (paths, `.keep_if(f)`), `{@const}`, `{#key}`, `{#await}` tasks and `key=` values, snippet arguments | Copies the Roc text verbatim, binds its free names in a prelude. The `{#if}` chain becomes a `Switch` key hole `if c0 "0" else ...` of copied conditions | TEMPLATES_DESIGN 4.4, 5.3, 5.7 |
| Handler leaves (`rhs` of a write, an `if` condition, an effect) | Opaque `Code` spans with their tokens, copied with source-map runs | [source] `gen.zig:343-354` (`Code`), `:2271-2310` |
| `<script>`, `<script module>` | Verbatim, after the imports | 5.8 |
| Script scan | Column-0 definitions only, and the model record type text (field names, type text per field); never Roc bodies | 5.2; `parse.zig` |
| Type walk | Record fields and list items of type text, through aliases and modules; no type check | [source] `zig/boink/src/typewalk.zig:1-15` |
| L3 label check | Reads string literals of `scope(...)`/`.writes(...)` with the P4 lexer | [source] `zig/boink/src/labels.zig:1-20` |

Boink has **no Roc parser**. It has a Roc lexer (517 lines, `lex.zig`) with bracket matching (`findTop`, `matching`) and a conservative binder scan (lambda parameters, block locals, `match` arm patterns, record field labels and puns). The handler statement parser is a fourth small grammar on top of those tokens.

### 2.3 The Roc compiler's Zig parser

| Fact | Detail |
|---|---|
| Pin | The repo pins a nightly **binary**: `.roc-version` = `nightly-2026-11-15-f25da45`, fetched by `scripts/fetch-tools.sh:10-35` into `tools/roc/roc`. No Roc source is in the repo or in `build.zig` |
| Source | Local checkouts of roc-lang/roc exist outside the repo (`~/dev/Karakatiza666/roc-1115` and others) and contain commit `f25da45` [measured] |
| Module | `src/parse` (tokenizer, Parser, AST, NodeStore: about 21,600 lines) imports the modules `base`, `collections`, `reporting` and `tracy` (about 100 more files). Entry points `parse.expr`, `parse.statement`, `parse.file` take a `base.CommonEnv` [source] `src/parse/mod.zig:85-171` at `f25da45` |
| Zig | Roc at `f25da45` declares `minimum_zig_version = "0.17.1"`; this repo's `tools/zig/zig` is 0.17.0 [measured]. Either boink moves to Roc's Zig or the parser is patched |
| Stability | 113 commits touched `src/parse` in the three months before `f25da45`, 22 in its last month (internal list types `SafeList`/`SafeMultiList` changed under the AST) [measured, `git log`]. It is not a published library; there is no API promise |
| AST of a write leaf | `Statement.decl` is `pattern = body`. `todo.done = v` is not a pattern: the parser reports "unexpected expression syntax" at `=` and makes a malformed node [measured, `a.roc`]. `count = count + 1` parses as a decl, then fails in canonicalization (duplicate definition, self-assignment) [measured, `c.roc`]. Roc's own write form is `$x = e` on a `var`. The 3.3 lowering written by hand (`var $boink_m = m`, record updates and an `over_todos` lens on `$boink_m` under a `match` with `_ => {}`, an `if` with no `else`, a `for` loop, a local, an `else if` chain; final `$boink_m`) passes `roc check`, builds and gives the expected model `{ count: 6, draft: "mid", todos: ["d"] }` [measured, `.tmp/probe_hb/b.roc`]. Copies were not checked (R-1) |
| Build cost | A second source pin to keep equal to the binary pin (the parser must accept what the compiler accepts); about 120 extra Zig files in every boink build, the LSP and the prebuilt static boink of the desktop package [inferred] |

So linking Roc's parser does not by itself remove boink's leaf handling: the leaves are not Roc syntax. Boink would have to rewrite the leaves before parsing (the token work of 3.2 anyway) or change the surface syntax to `$`-writes. What the parser would add over the lexer is an exact binder scope; that is worth it only if the conservative scan (5.3) proves wrong in practice.

## 3. Design of the recommendation

### 3.1 What the user writes

The calc keydown (`examples/calc/Calc.boink:67-75`, an `if` chain today) as a `match`. The parameter `e` is an `Html.KeyEvent` (row KE1), so the `match` is on its key, `e.key`:

```html
<div class="calc" tabindex="0" onkeydown={|e|
	match e.key {
		"Backspace" => { display = back(display) }
		"Escape" => {
			display = "0"
			acc = 0
			op = None
			fresh = Bool.True
			error = ""
		}
		"m" => { memory = value(display) }
		k if is_digit(k) => { display = type(display, fresh, k); fresh = Bool.False }
		_ => {}
	}
}>
```

| Rule | Detail |
|---|---|
| Body | A Roc block body: statements on lines, or split by `;` on one line. It needs no final expression (boink adds `$boink_m`) |
| Leaf `path = e` | At the start of a statement, the root of `path` a model field, an `{#each}` item, a snippet path alias, or `model`. Inside `e` the root is the old value (as today) |
| Leaf `drop(x)`, `select` | As today |
| A local `name = e` whose root is no template name | A Roc local, untouched. A local that is a model field name is a write by construction (no shadowing: 4.4's clash rules) |
| Where leaves may stand | In the body and in nested brace blocks of statements (`if`, `else`, `match` branch bodies, `for`, `while`, a bare block). Not inside `(`, `[`, a lambda, or an expression block on the right of `=`: boink error `WRITE`, "a write must be a statement of the handler, not inside an expression or a lambda" (Roc forbids `var` reassignment in a lambda anyway) |
| A `match` branch that writes | Its body in braces (`"m" => { memory = ... }`), since a leaf is a statement. Boink error with the rewrite if the braces are missing |
| Exhaustiveness, types, guards, patterns | Roc's, reported at the user's text through the source map |
| Effects | Found on tokens, as today (`lex.Tok.effect`): a `name!` call anywhere in the body, also inside one `match` branch or a loop, makes the whole handler a `Ctx` handler, as an `if` does today |
| `return` at the handler's level | Boink error: the act must end with the model (and the V end rules hold) |

### 3.2 What boink scans

All on the tokens it already has (`lex.zig`): one walk over the body with a stack of open groups.

| Step | Rule |
|---|---|
| Statement start | The first token of the body, a token after a top-level `;`, a token with a newline before it at the depth of its group (Roc's continuation rules: a line that starts with a binary operator, `.`, `->`, `|>`, `else`, or a closer continues), the first token after `{` or `=>` |
| Statement group | A `{` that is not a record: the next tokens are not `name :`, `name ,`, `..` (the scanner's record rule of 5.3). `(`, `[`, a lambda body and the right side of `=` are expression groups: no leaf inside |
| Leaf | At a statement start in a statement group: `path =` (top-level `=`, not `==`) with a template root; `drop(x)`; `select` |
| Run | Leaves in one statement group with no statement between them other than locals and effects that write nothing. A run is V's arm (3.3) |
| Roc binders | Names that Roc binds in the body are not template names there: `match` pattern binders (`k if ...`, `Ok(t) =>`, record and list destructures), `for x in`, lambda parameters, block locals. Free-name substitution (3.3) skips them in their scope, and the no-shadowing rule (TEMPLATES_DESIGN 4.4) covers them: a binder named like a model field, an `{#each}` item or the handler parameter is a `NAME CLASH` error. Without the rule `Ok(count) => { total = total + count }` on a model with a field `count` lowers to `$boink_m.total + $boink_m.count`: it compiles (Roc only warns that the binder is unused) and adds the field, not the parsed number [measured, R0.5]. R1 goldens: the clash error for a `match` binder, a `for` binder and a block local, and a binder with a non-field name that is not substituted |
| Continued lines | A line that starts with `\|>`, `.`, `else`, `->`, a binary operator (`+`, `-`, `*`, `==`, `and`, ...) or a closer continues the statement above it: it is never a statement start, so `xs = xs` on one line and `\|> List.append(1)` on the next is one leaf. A record literal in an `if` condition (`if pos == { x: 0, y: 0 } { ... }`) is an expression group by the record rule of this table (`name :` after the `{`), so the statement block is the `{` after it. R1 goldens for each of these; the hand lowering of all five forms passes `roc check` and runs [measured, R0.5] |

This replaces `parseStmt` with a classifier: it does not need to know `if`, `match` or `for`, only braces, statement starts and the record rule. A misread risk is a record literal at statement level (never a statement in Roc, since it would be an unused value: a Roc error) and a `{` after `=>` that is a record value of an arm in an expression `match` (an expression group, because it is on the right of `=`).

### 3.3 Lowering

```roc
# sketch of the act; the leaves are the only text boink writes
1 => {
	var $boink_m = m
	Ctx.edit!(boink_ctx, "arm", "1")             # base report (V), first line
	match ev {                                   # copied
		"Backspace" => {                         # copied
			Ctx.edit!(boink_ctx, "arm", "2")     # run 0 (V)
			$boink_m = { ..$boink_m, display: $boink_m.display.drop_last_char() }
		}
		...
		_ => {}                                  # copied
	}
	$boink_m
}
```

| Part | Form |
|---|---|
| Opening | `var $boink_m = m` (the last use of the parameter `m`) |
| Free names | A free model name in copied text becomes `$boink_m.f` (an item `boink_item_K($boink_m, env, d)`), so it reads the current model, as the prelude does today. Inside a write's right side, the names are hoisted to fresh locals right before the leaf (`boink_r3 = $boink_m.draft`) so that no closure given to `boink_over_*` captures the model (5.8 rule 1). In every handler, a name read in a lambda (a task, a reply or a callback such as `count_if`) is hoisted before its statement in the same way, with its field path; a lambda in the condition of a `while` reads in place |
| Leaf write | `$boink_m = <today's writePlace on $boink_m>`: `{ ..$boink_m, f: e }`, `boink_over_f($boink_m, |f| e)`, `boink_over_K($boink_m, env, d, |x| e)`. Edits: today's `renderEdit` lines, then the reassignment |
| `model = e` | `$boink_m = e` |
| `drop(x)`, `select` | `$boink_m = boink_drop_K($boink_m, env, d)`, `boink_select_K` |
| V report | First line of each run: `Ctx.edit!(boink_ctx, "arm", "<2^(k+1)>")`, run `k` in source order, at most 58 runs with a set (BOINK_RUN_WRITES 3.2 limit), else no reports. Base report first in the act. The op's `b` gets token 0 (static set), `#b<base>`, `#<run k>` as today. Engine: unchanged |
| In a loop | A run inside `for`/`while` reports on every iteration; the reports OR, the cost is one `say!` per iteration. The 2,000-row `update_10th` would make 200 calls: acceptable, and a run in a loop body may report once before the loop instead (a later optimisation, R3). Measured in R0.3: 200 reports add no allocation and about 1 ms. An edit statement in a loop (`for x in xs { ys = ys.append(f(x)) }`) reports one edit per iteration. The host keeps the reports in a growable list (`EDIT_NUMS` in `hostlib/engine/engine.zig`, two `u64` per `append 1`); there is no per-act limit, only memory (out of memory traps). The Roc side keeps nothing: `Ctx.edit!` is one `say!` per report. The desktop host forwards to the same engine |
| End | `$boink_m` |
| A handler with no control flow and one leaf | May keep today's direct form `{ prelude; { ..m, f: e } }` (no `var`) if R1 measures it smaller. R0 measured it equal (8.2: acts 1 and 7 byte-identical), so R1 can use `var` everywhere |

The never-wrong rules of BOINK_RUN_WRITES 3.4 hold: the static set is still the union; a run's report is its first line, before any of its leaves; an act that leaves early (a `crash`, or a `?` at statement level, which is a type error in an act that returns the model) never sends wrong reports, since a missing run report only means "did not run" when the base report came, and the run did not run. `return` is rejected (3.1).

### 3.4 What changes in boink

| Part | Change | Size [inferred] |
|---|---|---|
| `Stmt`, `parseStmts`, `parseStmt` (`gen.zig:356-363`, `:892-933`) | Replaced by a `Body` (the token range, its leaves, its runs, the expression groups) and the classifier of 3.2 | -80, +200 |
| `renderStmts`, `renderStmt` `.if_` (`gen.zig:2241-2347`) | Replaced by a splice: copy the body's spans, substitute free names, replace each leaf with its lowering, insert run reports. The leaf cases (`write`, `model`, `drop`, `select`) keep their code on `$boink_m` | -110, +150 |
| The `.if_` walks (`gen.zig:85`, `:117`, `:1066`, `:1124`, `:1355`, `:2357`, `:2531`, `:2647`, `:3051`, `:4270`, `:4365`; `scope.zig:100`, `:258`, `:277`; `lsp_analyze.zig:874`, `:975`) | Become loops over the leaf list: simpler, and no new case per Roc form | -150, +60 |
| Names (`bindings`, `prelude`, `gen.zig:1759-1800`) | Substitution in place for reads; hoisting for write right sides | +80 |
| TEMPLATES_DESIGN 4.5, 5.5, 5.8; BOINK_RUN_WRITES 3.1 (arm = run) | Docs | - |
| Goldens | Every template with a handler changes its generated code (byte identity is not a goal). New goldens: `match`, `for`, a local, a leaf in a lambda (error), a missing brace on a writing branch (error) | - |

Total: about 6 files, +500 / -350 lines in `zig/boink/src/`, and goldens.

## 4. Options compared

| | (a) Extend the hand parser | (b) Roc's Zig parser and AST | (c) Today: hand skeleton, opaque leaves | (d) Roc block, `var` threading (recommended) |
|---|---|---|---|---|
| Control flow the user gets | What boink adds, one form at a time: `match` (V2m), then `let`/blocks, `for` ... | All of Roc, once the leaves parse (they do not: 2.3) | `if`/`else if`/`else` | All of Roc |
| Precompiled sets, V | Kept; each form needs its arm rule | Kept; walk the AST for leaves and blocks | Kept; arms only for `if` | Kept; arms as leaf runs for every form, engine unchanged |
| Errors | Boink's own messages per form, Roc's for leaves | Roc's parse errors; boink's for leaves | As (a) | Roc's for all Roc text (source-mapped); boink's for leaves only |
| LSP, formatting | Each form in hover and scope walks; copied text keeps its format | Exact scopes from the AST | As today | Leaf hover and run sets; binder scan as today; copied text keeps its format |
| Size of the change | `match` alone: `Stmt`, `parseStmt`, scope, lowering, exhaustiveness, 16 walks (BOINK_RUN_WRITES 13.3): about 400 lines; then again per form | A second source pin and about 120 Zig files in the build, the Zig move to 0.17.1, an AST walk and a span splice (as (d)) on top: more than (d) | 0 | About 6 files, +500 / -350 lines |
| Risks | Re-implements Roc grammar piecemeal (the user's concern); drift with Roc syntax | Parser API churn (113 commits in 3 months); malformed nodes for boink leaves; build and binary size | The `if (x == { a: 1 })` quirk, no `match`, no loop | R-1 to R-4 below |

(e), write sets from Roc's types or effects, or from run time only: Roc has no effect or write information to read (a record update has the record's type; the compiler does not say which fields changed), and run-time compares were rejected (BOINK_RUN_WRITES 5, option C: the host knows no layout, O(model) per write). Run-time reports are V itself; (d) is how V gets every construct.

## 5. Steps

| Step | Work | Gate |
|---|---|---|
| R0 | Probe (capped, a worktree): hand-write the (d) lowering of the TodoMVC template keydowns and the calc keydown (as a `match`); compare with `boink emit`'s output today: release `--opt=size` bytes, `examples/copies_l3/app.roc`-style copy check (a write under `var $boink_m` stays in place, R-1), hole calls on the check host | A table here: bytes per act with and without `var`, copy check result. **Done** (2026-11-26, section 8): in place, 0 or -94 B per act, the `match` gives the `if`-chain counts |
| R1 (replaces V2m, before or with V2). **Done** (section 9) | Sections 3.1 to 3.4; V2's arm analysis on runs | `boink-test`; `boink-lsp-test` with a `match` hover; new goldens (3.4); calc keydown as a `match` gives the V3cp `if`-chain hole calls (BOINK_RUN_WRITES 13.2, column "u, E2b"); every example builds; sizes per BOINK_RUN_WRITES 12.5; mutants: drop one run report (check host fails), treat a leaf in a lambda as a write (golden fails) |
| R2 (done with R1) | Docs: TEMPLATES_DESIGN 4.5, 5.5, 5.8; BOINK_RUN_WRITES 3.1; CHANGELOG (a boink minor version: `;`-separated bodies keep working, `if (x == {..})` parentheses no longer needed) | Links checked |
| R3 | Later: a run inside a loop reports once before the loop; optionally the Roc parser for exact binder scopes if the scan misses one | Measured need |

## 6. Risks

| # | Risk | Check |
|---|---|---|
| R-1 | `var $boink_m = m` and `$boink_m = boink_over_f($boink_m, ...)` may not keep writes in place (a list field copied on append) | **Checked in R0 (R0.3): writes stay in place**, as today's lowering, also in a loop. The fallback below is not needed. Fallback, had it copied: thread with `boink_m<k>` names per run inside each statement group (the group is copied text, so a run's model name is local to it) and keep `var` only across groups; or keep today's lowering for bodies with only `if` |
| R-2 | Statement starts by newline follow Roc's continuation rules; a wrong split misreads a leaf | Only `path =` at a statement start is a leaf, and a misread one is a Roc error at the user's text (a stray `=`), not a silent write. Goldens for continued lines |
| R-3 | Free-name substitution with a missed binder rewrites a local's use | The scan is conservative today (5.3); a local or pattern named like a model field is a `NAME CLASH` error, so a substitution can only hit a template name |
| R-4 | Report cost per run in loops | Measured in R0 (R0.3): `update_10th` as a loop with a run report per iteration (200 reports) allocates the same bytes as with none and makes the same hole calls; R3 stays an optimisation |
| R-5 | Roc changes `var` rules | `var` is Roc's own documented reassignment form; the leaves lower to it, so a change shows in `roc check` of every golden |

## 7. Open questions

| # | Question | Recommended answer |
|---|---|---|
| Q1 | Keep `;` as a separator, though Roc has none? | Yes: one-line attributes need it; boink turns a top-level `;` into a newline |
| Q2 | Allow a write without braces in a `match` branch (`"m" => memory = 0`)? | No: Roc's branch is an expression; braces keep the body Roc. Boink's error shows the rewrite |
| Q3 | Allow writes inside lambdas (`xs.for_each(|x| count = ...)`)? | No: Roc forbids `var` reassignment in a lambda; `for x in xs { ... }` is the form |
| Q4 | Link the Roc parser for exact binder scopes? | Not now (2.3). Revisit if a missed binder is reported, or if Roc publishes the parser as a package |
| Q5 | V numbering: runs replace `if` arms in BOINK_RUN_WRITES 3.1, also when V2 lands before R1? | Land R1 with or before V2, so V2 implements runs once |

## 8. R0 results

Probe of 2026-11-26 on master `b8a6164`, in a worktree (`.tmp/wt-r0`, boink built fresh there). Files: `.tmp/r0/` (`make_r0.py` makes every variant from `boink emit` output; `build_one.sh`, `cap.sh`, `queue1.sh`, `queue2.sh`, `smoke.sh`, `cp_smoke.mjs`, `engine-e2b-h1.patch`, `probes/`, `out/`, logs). Sizes are release wasm (`roc build --opt=size`, `release-ops`), host and app linked together. Hole calls: check host (`ops` flavor, render law and `verify` on), Chromium, the V3p and V3cp drivers (`.tmp/v3p/smoke.mjs`, `.tmp/v3cp/smoke.mjs`). Every build and smoke ran as a capped job (`flock`, `MemoryMax=16G`, `timeout 600`) [measured]. No tracked file changed except this one.

**E2b on master.** `.tmp/v3cp/engine-e2b.patch` does not apply to master: H1 (`c4a1137`) made handler write sets `u32` set ids. `.tmp/r0/engine-e2b-h1.patch` ports it as BOINK_RUN_WRITES 3.3 row "Join, with H1" says: the `ARMSETS` entries are set ids (`writeSet(setOf(token))`, made in a pass after the handler's static set, since `ACC` is shared), and `runActs` joins the entries that ran with `joinSets` (no memo; one arm and an empty base, the case of every act here, makes no new set). It is a probe engine, not V1.

### 8.1 What was lowered

| App | Variant | Keydown acts |
|---|---|---|
| TodoMVC | tb0 | Today's template (`model = add_key(e, model)`, `todo = edit_key(e, todo)`, the drop `if`), `boink emit` |
| | tb0v | tb0 with the three keydown acts in the 3.3 form (`var $boink_m = m`, leaves as reassignments, free names as `$boink_m.f` or `boink_item_0($boink_m, env, d)`, right sides read into `boink_r<k>` locals before a leaf that passes a closure) |
| | ts2 | V3's template form (BOINK_RUN_WRITES 12.7 s2: the new-todo keydown as statements, the edit keydown as `if Enter { commit } else if Escape { two field writes }`), `boink emit` |
| | ts2v | ts2's keydown acts in the 3.3 form |
| | tu2, tu2v | ts2 and ts2v with one act table (3.2) and V reports: today's `if` arms (as 12.7 u2) and R1 runs (first line of each run); op `b` `"7 #b0 #7"`, `"162 #b0 #2 #160"`, `"2 #b0 #2"` |
| calc | cs | Today's `if` chain, `boink emit` |
| | csv | The `if` chain in the 3.3 form |
| | cmv | The keydown as a `match` on the key in the 3.3 form: `k if is_digit(k)`, `"+" \| "-" \| "*" \| "/"`, `"=" \| "Enter" if op == Div and value(display) == 0`, `"=" \| "Enter"`, `"Backspace"`, `"Escape"`, `"m"`, `_ => {}` |
| | cmvh, cmvg | Two other `match` forms (8.2): cmvh with guards on the script helpers for the operator and `=` arms (`k if op_of(k) != None`, `k if is_eq_key(k)`), cmvg with every arm a guard |
| | cu, cmvu (cmvhu, cmvgu) | One act table and V reports (13.1 u: keydown and the `=` click): cs's `if` arms, cmv's runs. Op `b` `"127 #b0 #3 #14 #16 #47 #1 #31 #64"` in both |

### 8.2 Bytes

TodoMVC, HEAD host (today's engine):

| Act | Today's lowering | `var` lowering | Delta |
|---|---|---|---|
| 1, new-todo keydown (tb0 / ts2) | - | - | 0 / 0 |
| 7, edit keydown (tb0 / ts2) | - | - | 0 / 0 |
| 8, drop keydown | - | - | -94 / -94 |
| All three, today's template (tb0, tb0v) | 97,048 | 96,954 | **-94** |
| All three, V3's form (ts2, ts2v) | 99,125 | 99,031 | **-94** |

The `var` form is never larger: LLVM gives byte-identical code for acts 1 and 7, and act 8 loses today's `boink_c = { ... }; if (boink_c) ... else m` shape (-94).

calc, HEAD host:

| Variant | Bytes | Against cs |
|---|---|---|
| cs, `if` chain, today | 84,667 | - |
| csv, `if` chain, `var` | 84,667 | 0 |
| cmv, `match`, `var` (the form of 3.1) | 85,731 | +1,064 |
| cmvh, `match`, helpers as guards, Backspace/Escape/m as string patterns | 85,739 | +1,072 |
| cmvg, `match`, every arm a guard | 84,889 | +222 |

The `var` lowering costs nothing here either. The `match` does: its string patterns cost about 850 B against `==` calls (cmvh to cmvg, the same arms: -850), and the guard chain about 220 B against the `if` chain. This is Roc's code for a `Str` pattern, not boink's lowering; a user who writes a key table as a `match` pays it, as in the script `match` of 13.2 (b0, +380 against the `if` chain). Not a reason to forbid it: it is the user's choice of form.

V reports and the E2b engine:

| Variant | HEAD, no reports (one table) | HEAD, reports | Reports | E2b, reports | Engine (E2b - HEAD, with reports) | Total from no V (HEAD, no table) |
|---|---|---|---|---|---|---|
| tu2, TodoMVC, `if` arms | 99,127 | 100,207 | +1,080 (7 lines) | 101,389 | +1,182 | +2,264 (from ts2 99,125) |
| tu2v, TodoMVC, runs | 99,033 | 100,113 | +1,080 (7 lines) | 101,295 | +1,182 | +2,170 (from ts2 99,125) |
| cu, calc, `if` arms | 84,668 | 86,592 | +1,924 (11 lines) | 87,779 | +1,187 | +3,112 (from cs 84,667) |
| cmvu, calc, `match` runs | 85,729 | 87,124 | +1,395 (11 lines) | 88,311 | +1,187 | +3,644 (from cs); +2,580 from cmv |
| cmvgu, calc, guard `match` runs | - | 86,767 | - | 87,954 | +1,187 | +3,287 (from cs) |

| Part | Bytes |
|---|---|
| Report lines, `if` arms against runs | Equal in TodoMVC (+1,080 both, as 12.7 u2 - s2); in calc the runs of the `match` are 529 B cheaper than the `if` arms (+1,395 against +1,924), so with V the `match` is +532 over the `if` chain (cmvu 87,124 against cu 86,592), not +1,064 |
| E2b on H1, an app with no `#` op (E2b - HEAD: tb0 +1,004, ts2 +1,005, cs +1,009) | About +1,005, against +763 before H1 (12.7): the second pass that makes the arm set ids and the `joinSets` call. V1 measures its own engine; this is an upper bound for the probe's code |
| E2b with the `arm` word | +1,182 to +1,187 (12.7: +941) |

### 8.3 Copy check (R-1, R-4)

`.tmp/wt-r0/probe_r0/cp/Cp.boink`: a model with `big : List(I64)` of 50,000 numbers (400 KB) and `rows`, 2,000 rows of `{ id, label, n }` in a keyed `{#each}`, both built at run time from the flags (as `examples/copies_l3/app.roc`). After each click the driver reads `app.stats.write`, the bytes Roc allocated in that handler (the measure of `tests/e2e/copies_test.roc`: a copy shows as the list's size or more). cpt is `boink emit`; cpv has every act in the 3.3 form; cpvu is cpv with a run report inside the loop. Check host with E2b, render law 13/0 and no page error in all three [measured, `.tmp/r0/cp3.log`].

| Click | R1 surface | Today (cpt) | `var` (cpv) | `var`, report in the loop (cpvu) |
|---|---|---|---|---|
| Append to `big`, 1st | `big = big.append(1)` | 800,064 | 800,064 | 800,064 |
| Append to `big`, 2nd, 3rd | same | 56, 56 | 56, 56 | 56, 56 |
| Two writes, then an append | `count = count + 1; big = big.append(count)` | 56 | 56 | 56 |
| Update every 10th row, `map_with_index` | `rows = rows.map_with_index(...)` | 64,064 | 64,064 | 64,064 |
| Update every 10th row as a loop (`update_10th`, 200 updates) | `for i in steps(rows.len()) { rows = bump_at(rows, i) }` | 56 (one update: no loop today) | 4,136 | 4,136 |
| Item update | `row.n = row.n + 1` | 72 | 72 | 72 |
| Two field writes of one item | `row.n = row.n + 1; row.label = "x"` | 72 | 72 | 72 |
| Edit appends, 1st, 2nd (`for _ in [1, 2, 3]` with `append 1` reports; today one append) | `rows = rows.append({...})` | 96,064, 56 | 96,064, 56 | 96,064, 56 |

**Verdict: writes under `var $boink_m` stay in place.** Every click allocates exactly what today's lowering allocates. The first append to each list is the growth of a list built with its exact length (`List.repeat`: 2 x 400 KB, then `rows` 1.5 x 64 KB), the same in both forms, and the next ones are 56 B. The loop of 200 item updates allocates 4,136 B, the 200 new label strings (a copy of `rows` would be 64 KB per iteration, 12.8 MB in all). `map_with_index` allocates a new list in both forms (64 KB): Roc's, not R-1. No fallback is needed; R1 can lower every body with `var`, including one leaf and no control flow (3.3 last row: the direct form is not smaller, so it can go).

R-4: 200 run reports in the loop (cpvu) add 0 B and about 1 ms, and give the same hole calls as cpv (4,001: the loop writes whole rows). The edit loop reports three `append 1` and mounts three rows with no keys call (10 hole calls against 4 for one append).

### 8.4 Hole calls of one event

TodoMVC (`.tmp/v3p/smoke.mjs`; the edit events on the first row):

| Host, variant | Key `a` | Enter (adds) | Edit key `x` | Escape | Enter (commits) | Enter, empty (drops) | Law, errors |
|---|---|---|---|---|---|---|---|
| HEAD, tb0 (today) | 11 | 15 | 12 | 11 | 11 | 7 | 14/0, 0 |
| HEAD, tb0v | 11 | 15 | 12 | 11 | 11 | 7 | 14/0, 0 |
| HEAD, ts2 / ts2v | 8 | 12 | 12 | 11 | 11 | 7 | 14/0, 0 |
| E2b, ts2 (no reports) | 8 | 12 | 12 | 11 | 11 | 7 | 14/0, 0 |
| E2b, tu2 (`if` arms) | 0 | 12 | 0 | 9 | 11 | 7 | 14/0, 0 |
| E2b, tu2v (runs) | 0 | 12 | 0 | 9 | 11 | 7 | 14/0, 0 |

The counts of 12.7 (u2: 0, 12, 0, 9) hold on master with the E2b port, in a capped run (the re-measure 12.7 asks for before V3), and the runs give the `if` arms' counts.

calc (`.tmp/v3cp/smoke.mjs`; keys to the root in the V3cp order):

| Event | cs, csv, cmv (HEAD and E2b, no reports) | cu, E2b (`if` arms) | cmvu, E2b (`match` runs) | 13.2 "u, E2b" |
|---|---|---|---|---|
| Digit `7` | 11 | 2 | 2 | 2 |
| `+` | 11 | 6 | 6 | 6 |
| `=` (7 + 8) | 13 | 11 | 11 | 11 |
| `=` dividing by zero | 14 | 2 | 2 | 2 |
| Backspace | 14 | 1 | 1 | 1 |
| Escape | 13 | 8 | 8 | 8 |
| `m` | 13 | 1 | 1 | 1 |
| Shift | 13 | 0 | 0 | 0 |
| Render law, errors | 25/0, 0 | 25/0, 0 | 25/0, 0 | 25/0, 0 |

All 14 keys and 11 clicks give the same counts under cu and cmvu, and the page state after each event (display, op sign, `M`, error, history rows, active buttons) is the same in every variant. **R1's gate holds on the hand lowering: the calc keydown as a `match` gives the V3cp `if`-chain counts.**

### 8.5 Binders and continued lines (boink session notes)

| Probe | Result |
|---|---|
| `.tmp/r0/probes/binder.roc`: `Ok(count) => { total = total + count }` on a model with `count: 100`, draft `"7"` | With the binder skipped: total 7. Substituted as `$boink_m.count`: total 100, and Roc reports only an unused variable warning. So the binder rule of 3.2 is needed for correctness, and the clash error keeps the user from relying on it silently |
| `.tmp/r0/probes/scan.roc`: a right side continued by a `\|>` line and a `.` line, an `if`/`else` right side split before `else`, a `+` line, a record literal in an `if` condition | The 3.3 lowering of each passes `roc check` and runs (`{ label: "big", n: 4, ... xs: [2, 2] }`). The scan rules are in 3.2 rows "Continued lines" |

### 8.6 Other findings

| # | Finding | For |
|---|---|---|
| 1 | calc's multi-line keydown (`onkeydown={\|e\|` then lines, then `}>` on its own line) emits a stray static attribute: `Static("}", "")` after `boink_on("keydown", 0, 0)` in the view and `{ c: 10, a: "}" ... }` in the op list (also in 13's `.tmp/v3cp/Calc.emit.roc`). The app works (no page error), but the root gets an attribute named `}` | boink session (R1 touches the handler scan) |
| 2 | Roc's `Str` patterns in a `match` cost about 850 B more than the same arms as `==` guards (8.2) | Docs: TEMPLATES_DESIGN 4.5 note for key tables |
| 3 | E2b on H1 costs about +1,005 B without `#` ops (+763 before H1) | V1: measure its engine against 12.5's budget |
| 4 | `document.querySelector('#app')` finds the page root (`<div id="app">` in `platforms/web/www/index.html`), not a template button with that id; a click on it does nothing. The first copy-check run used `id="app"` and was repeated with `id="bigapp"` | Test authors |

### 8.7 Recommendation

R1 lowers every handler body with `var $boink_m` (3.3), with no fallback: it is in place (8.3), not larger (8.2: 0 or -94 B per act), and gives V's counts with runs (8.4). The direct form for a one-leaf body is not needed. The `match` costs are Roc's string patterns, and with V its runs are cheaper than `if` arms, so the user's form choice stands as 3.1 shows it.

## 9. R1 results

Built 2026-11-27 (boink 0.16.0) in a worktree, every build and test a capped job [measured].

### 9.1 What is built

| Part | Where |
|---|---|
| Classifier (3.2): `;` as a statement break, statement starts with Roc's continued lines, statement groups and `match` branch groups from braces and the record rule, leaves, runs, the hoist point of each token | `gen.zig` `classify`, `leafAt`, `breaksAt`, `stmtRecord`, `isArmGroup` |
| Free names: `lex.freeUsesBinders` over the body with the write targets left out; the binders it finds are checked against the template names (`NAME CLASH`) | `lex.zig`, `gen.zig` `classify`, `clashWhat` |
| Lowering (3.3): `var $boink_m = m`, the parameter bound once (`e = ev`), the body copied line by line and indented by depth, template names read in place, `boink_r` locals before a leaf that gives a closure, `{@const}` reads before their statement, `} else` joined, comments kept | `gen.zig` `splice`, `renderLeaf`, `renderEdit`, `subst`, `readOf` |
| Errors: `WRITE`, `MATCH BRANCH` (with the rewrite), `RETURN`, `NAME CLASH`; `STATEMENT` keeps "Nothing after `=`" | `gen.zig` |
| Leaf-list walks in place of the `.if_` walks: write set, written places, mode, edit lists, drop self, notes, `Ctx` need | `gen.zig` |
| V run reports and `#b`/`#` op tokens behind `Options.arm_reports` (`boink emit`/`gen --arm-reports`), off by default: master's engine has no V1, and an unknown `arm` word turns off the edit reports of the event | `gen.zig` `armTokens`, `runSets`, `armReport`; `main.zig` |
| `write` and `run` rows in `boink explain` (with `len` in the JSON); the hover shows them and their handler | `gen.zig` `explainLeaves`, `lsp_analyze.zig` `explainAt` |
| Bug of 8.6 #1: the parser skips the white space before the `}` of a braced attribute value | `parse.zig` `hole` |

### 9.2 calc hole calls (the R1 gate)

The keydown of `examples/calc/Calc.boink` as the `match` of 3.1, `boink gen --arm-reports`, the check host (`ops` flavor) with the E2b probe engine (`.tmp/r0/engine-e2b-h1.patch`), `.tmp/v3cp/smoke.mjs`:

| Event | Digit `7` | `+` | `=` | `=` by zero | Backspace | Escape | `m` | Shift | Law, errors |
|---|---|---|---|---|---|---|---|---|---|
| R1, no reports | 11 | 11 | 13 | 14 | 14 | 13 | 13 | 13 | 25/0, 0 |
| R1, `--arm-reports` | 2 | 6 | 11 | 2 | 1 | 8 | 1 | 0 | 25/0, 0 |
| BOINK_RUN_WRITES 13.2 "u, E2b" | 2 | 6 | 11 | 2 | 1 | 8 | 1 | 0 | 25/0 |

The generated keydown is the hand lowering cmv of 8.1 (`op_of(ev)` for `op_of(e)`).

### 9.3 Gates

On `b28965d` with the R1 change, each a capped job (16 GB, 600 s), one at a time: `zig build boink-test` (every golden regenerated, the new goldens of 9.1, every example `boink check`), `boink-lsp-test` (with the `match` hover), `e2e-templates` (19 of 19, with the build-and-exec roc shim), `dvui-tpl`, `e2e-web-1`, `e2e-web-2`, `l3-sets`, `parity-web`, `blitz-host`, `blitz-test-2`, `blitz-test-3`, `sizes`: all pass. `markup.zig` is unchanged, so `scripts/blitz.sh specs_app` was not needed.

### 9.4 Mutants

| Mutant | Result |
|---|---|
| boink drops the report of arm 1 (the `+` branch, and the `else` of the `=` click), calc with `--arm-reports` on the E2b check host | Killed: render law 25/13, "broken promise: read set: after the keydown handler ... a hole changed"; `+` makes 0 hole calls and the op sign stays empty |
| A write in a lambda or an expression block is not rejected (the `WRITE` check off) | Killed: `err_write_lambda` exits 0, `err_write_expr` gives another message |
| A `match` pattern name is not a binder (substituted) | Killed: `err_binder_match` exits 0, and the act reads `total + boink_r1` with `boink_r1 = $boink_m.count`, the field, not the parsed number (the R0.5 bug) |

### 9.5 Sizes

`scripts/perf-record.sh sizes`: no size over its budget; one changed, `web/size/todomvc.wasm` 97,048 to 96,954 B (-94 B, the drop act of 8.2), recorded in `perf/sizes.tsv`. The other 10 sizes and runtime.js are unchanged.

### 9.6 Not done (R1b, V2)

| Item | Why |
|---|---|
| Run reports on by default, one act table for every act with the `Ctx` | V1 (engine) is not on master; V2 turns `arm_reports` on and makes the one table (BOINK_RUN_WRITES 3.2, 12.3) |
| A run in a loop reports once before the loop | R3 |
