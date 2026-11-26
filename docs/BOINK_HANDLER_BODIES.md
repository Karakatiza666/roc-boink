# Boink: handler bodies as Roc blocks

Status: design, 2026-11-26. No source is changed. It answers the user's question of 2026-11-26 on handler bodies ("I actually thought we could put any expression in the handler ... why we have to parse that manually") and sets the final form of plan row V2m in `docs/BOINK_CONSOLIDATE.md`. Step prefix: R.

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

V2m under this recommendation: **no `match` statement is added to boink's grammar.** V2m is replaced by step R1 (section 5): the body is a Roc block, so `match`, `for` and the rest work in one change, and V2 numbers leaf runs in place of `if` arms. The calc_tpl gate of V2m (the keydown as a `match` gives the V3cp `if`-chain counts) stays as R1's gate.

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
| Holes `{e}`, attribute values, `{#if}` / `{:else if}` conditions, `{#each}` sources (paths, `.keep_if(f)`), `{@const}`, `{#key}`, snippet arguments | Copies the Roc text verbatim, binds its free names in a prelude. The `{#if}` chain becomes a `Switch` key hole `if c0 "0" else ...` of copied conditions | TEMPLATES_DESIGN 4.4, 5.3, 5.7 |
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

The calc_tpl keydown (`examples/calc_tpl/Calc.boink:67-75`, an `if` chain today) as a `match`:

```html
<div class="calc" tabindex="0" onkeydown={|e|
	match e {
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
| `return` at the handler's level | Boink error: the act must end with the model (and the V end rules hold) |

### 3.2 What boink scans

All on the tokens it already has (`lex.zig`): one walk over the body with a stack of open groups.

| Step | Rule |
|---|---|
| Statement start | The first token of the body, a token after a top-level `;`, a token with a newline before it at the depth of its group (Roc's continuation rules: a line that starts with a binary operator, `.`, `->`, `|>`, `else`, or a closer continues), the first token after `{` or `=>` |
| Statement group | A `{` that is not a record: the next tokens are not `name :`, `name ,`, `..` (the scanner's record rule of 5.3). `(`, `[`, a lambda body and the right side of `=` are expression groups: no leaf inside |
| Leaf | At a statement start in a statement group: `path =` (top-level `=`, not `==`) with a template root; `drop(x)`; `select` |
| Run | Leaves in one statement group with no statement between them other than locals and effects that write nothing. A run is V's arm (3.3) |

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
| Free names | A free model name in copied text becomes `$boink_m.f` (an item `boink_item_K($boink_m, env, d)`), so it reads the current model, as the prelude does today. Inside a write's right side, the names are hoisted to fresh locals right before the leaf (`boink_r3 = $boink_m.draft`) so that no closure given to `boink_over_*` captures the model (5.8 rule 1) |
| Leaf write | `$boink_m = <today's writePlace on $boink_m>`: `{ ..$boink_m, f: e }`, `boink_over_f($boink_m, |f| e)`, `boink_over_K($boink_m, env, d, |x| e)`. Edits: today's `renderEdit` lines, then the reassignment |
| `model = e` | `$boink_m = e` |
| `drop(x)`, `select` | `$boink_m = boink_drop_K($boink_m, env, d)`, `boink_select_K` |
| V report | First line of each run: `Ctx.edit!(boink_ctx, "arm", "<2^(k+1)>")`, run `k` in source order, at most 58 runs with a set (BOINK_RUN_WRITES 3.2 limit), else no reports. Base report first in the act. The op's `b` gets token 0 (static set), `#b<base>`, `#<run k>` as today. Engine: unchanged |
| In a loop | A run inside `for`/`while` reports on every iteration; the reports OR, the cost is one `say!` per iteration. The 2,000-row `update_10th` would make 200 calls: acceptable, and a run in a loop body may report once before the loop instead (a later optimisation, R3) |
| End | `$boink_m` |
| A handler with no control flow and one leaf | May keep today's direct form `{ prelude; { ..m, f: e } }` (no `var`) if R1 measures it smaller |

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
| R0 | Probe (capped, a worktree): hand-write the (d) lowering of the TodoMVC template keydowns and the calc_tpl keydown (as a `match`); compare with `boink emit`'s output today: release `--opt=size` bytes, `examples/copies.roc`-style copy check (a write under `var $boink_m` stays in place, R-1), hole calls on the check host | A table here: bytes per act with and without `var`, copy check result |
| R1 (replaces V2m, before or with V2) | Sections 3.1 to 3.4; V2's arm analysis on runs | `boink-test`; `boink-lsp-test` with a `match` hover; new goldens (3.4); calc_tpl keydown as a `match` gives the V3cp `if`-chain hole calls (BOINK_RUN_WRITES 13.2, column "u, E2b"); every example builds; sizes per BOINK_RUN_WRITES 12.5; mutants: drop one run report (check host fails), treat a leaf in a lambda as a write (golden fails) |
| R2 | Docs: TEMPLATES_DESIGN 4.5, 5.5, 5.8; BOINK_RUN_WRITES 3.1; CHANGELOG (a boink minor version: `;`-separated bodies keep working, `if (x == {..})` parentheses no longer needed) | Links checked |
| R3 | Later: a run inside a loop reports once before the loop; optionally the Roc parser for exact binder scopes if the scan misses one | Measured need |

## 6. Risks

| # | Risk | Check |
|---|---|---|
| R-1 | `var $boink_m = m` and `$boink_m = boink_over_f($boink_m, ...)` may not keep writes in place (a list field copied on append) | R0 copy check. If it copies: thread with `boink_m<k>` names per run inside each statement group (the group is copied text, so a run's model name is local to it) and keep `var` only across groups; or keep today's lowering for bodies with only `if` |
| R-2 | Statement starts by newline follow Roc's continuation rules; a wrong split misreads a leaf | Only `path =` at a statement start is a leaf, and a misread one is a Roc error at the user's text (a stray `=`), not a silent write. Goldens for continued lines |
| R-3 | Free-name substitution with a missed binder rewrites a local's use | The scan is conservative today (5.3); a local or pattern named like a model field is a `NAME CLASH` error, so a substitution can only hit a template name |
| R-4 | Report cost per run in loops | R3; measure in R0 with `update_10th` |
| R-5 | Roc changes `var` rules | `var` is Roc's own documented reassignment form; the leaves lower to it, so a change shows in `roc check` of every golden |

## 7. Open questions

| # | Question | Recommended answer |
|---|---|---|
| Q1 | Keep `;` as a separator, though Roc has none? | Yes: one-line attributes need it; boink turns a top-level `;` into a newline |
| Q2 | Allow a write without braces in a `match` branch (`"m" => memory = 0`)? | No: Roc's branch is an expression; braces keep the body Roc. Boink's error shows the rewrite |
| Q3 | Allow writes inside lambdas (`xs.for_each(|x| count = ...)`)? | No: Roc forbids `var` reassignment in a lambda; `for x in xs { ... }` is the form |
| Q4 | Link the Roc parser for exact binder scopes? | Not now (2.3). Revisit if a missed binder is reported, or if Roc publishes the parser as a package |
| Q5 | V numbering: runs replace `if` arms in BOINK_RUN_WRITES 3.1, also when V2 lands before R1? | Land R1 with or before V2, so V2 implements runs once |
