#!/usr/bin/env bash
# `boink migrate` (docs/SCRIPT_MODULE_DESIGN.md 6.1) on a small tree, written here so that no
# other test (and no later `boink migrate` of tests/) reads it as templates.
# Usage: run.sh <boink> <roc> <work dir> (scripts/boink-test.sh runs it).
#
# | File                    | Row of 6.1                                                    |
# |-------------------------|---------------------------------------------------------------|
# | app/Counter.boink       | 3: `init!` with its comment, an import once, an `expect`; the block goes; the old word in markup stays |
# | app/Card.boink          | 5: `Card.Counted` in app.roc; 6: `Card.Other` in Card itself  |
# | app/routes/Layout.boink | the root layout: `init` and `tabs` go, `shared` stays (2)     |
# | app/routes/about/Page.boink | 4: only known names: the block is the normal script       |
# | app/Bad.boink           | an error in the markup between the scripts                    |
# | app/Crlf.boink          | CRLF line ends stay                                           |
# | lib/Shared.boink        | a link (app/Shared.boink), written once; `S.Row` through `import Shared as S` |
# | md/Page.md              | a file that the plugin of md/Build.roc claims; a script in a code block stays |
# | pkg/Tone.boink          | no app.roc: a line, and `--library` moves `Tone`              |
# | err/Two.boink           | two normal scripts: not migrated, a line                      |
# Then: --check writes nothing and exits 1; a second run changes nothing; no DIR is `.`.
set -u
boink=$1
work=$3
rm -rf "$work"
mkdir -p "$work"
cd "$work" || exit 1
fail=0
bad() { echo "FAIL migrate_script: $*"; fail=1; }
# The tree before: in/.
mk() { mkdir -p "$(dirname "$1")"; cat > "$1"; }
mk in/app/app.roc <<'EOF'
app [Model, main] { pf: platform "../../nowhere/main.roc" }

import Card
import Shared as S

Model : { a : Card.Counted, rows : List(S.Row) }
EOF
mk in/app/Counter.boink <<'EOF'
<script lang="roc">
import core.Ctx

Model : { n : U64 }

start : Str -> U64
start = |s| U64.from_str(s) ?? 0
</script>

<script module lang="roc">
import core.Ctx
import core.Http

# The first model, from the flags.
init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	n = start(flags)
	{ n }
}

expect start("2") == 2
</script>

<!-- <script module lang="roc"> is the old word -->
<p title="<script module lang=&quot;roc&quot;>">{n}</p>
EOF
mk in/app/Card.boink <<'EOF'
<script lang="roc" component>
# What the card counts.
Counted : { count : U64 }
Props : { c : Counted, o : Other }

Other : { x : U64 }

show : Card.Other -> Str
show = |o| o.x.to_str()
</script>

<p>{c.count}</p>
EOF
mk in/app/routes/Layout.boink <<'EOF'
<script lang="roc">
Model : { open : Bool }
</script>

<script module lang="roc">
init : Str -> Model
init = |_| { open: Bool.False }

tabs = []

shared = 1
</script>

<main>{@render children()}</main>
EOF
mk in/app/routes/about/Page.boink <<'EOF'
<script module lang="roc">
import mobile.Mobile

screen : Mobile.Screen
screen = Mobile.sheet
</script>

<p>About</p>
EOF
mk in/app/Bad.boink <<'EOF'
<script lang="roc">
Model : {}
</script>
<p>{unclosed</p>
<script module lang="roc">
init! = |_, _| {}
</script>
EOF
printf '<script lang="roc">\r\nModel : {}\r\n</script>\r\n\r\n<script module lang="roc">\r\ninit! = |_, _| {}\r\n\r\nk = 1\r\n</script>\r\n' > in/app/Crlf.boink
mk in/lib/Shared.boink <<'EOF'
<script lang="roc">
Row : { id : U64 }
Model : { rows : List(Row) }
</script>

<script module lang="roc">
init! = |_, _| { rows: [] }

first = |m| List.first(m.rows)
</script>
EOF
ln -s ../lib/Shared.boink in/app/Shared.boink
mk in/lib/app.roc <<'EOF'
app [Model, main] { pf: platform "../../nowhere/main.roc" }
EOF
mk in/pkg/Tone.boink <<'EOF'
<script lang="roc" component>
Props : { t : Tone }
Tone : [Hi, Lo]
</script>
EOF
mk in/md/Build.roc <<'EOF'
app [build] {
	pf: platform "../../nowhere/main.roc",
	md: "plugins/md/main.roc",
}
EOF
mk in/md/plugins/md/main.roc <<'EOF'
configure = |opts, _env| Ok(({ claims: [".md"], virtual: [] }, opts))
EOF
mk in/md/app.roc <<'EOF'
app [Model, main] { pf: platform "../../nowhere/main.roc" }
EOF
mk in/md/Page.md <<'EOF'
---
title: Page
---
<script lang="roc">
Model : { n : I64 }
</script>

<script module lang="roc">
init! = |_, _| { n: 0 }
</script>

# Page

```
<script module lang="roc">
init! = |_, _| { n: 0 }
</script>
```
EOF
mk in/err/Two.boink <<'EOF'
<script lang="roc">
a = 1
</script>
<script lang="roc">
b = 2
</script>
EOF

# The tree after: want/.
cp -a in want
mk want/app/Counter.boink <<'EOF'
<script lang="roc">
import core.Ctx
import core.Http

Model : { n : U64 }

start : Str -> U64
start = |s| U64.from_str(s) ?? 0

# The first model, from the flags.
init! : Str, Ctx(Model) => Model
init! = |flags, _ctx| {
	n = start(flags)
	{ n }
}

expect start("2") == 2
</script>

<!-- <script module lang="roc"> is the old word -->
<p title="<script module lang=&quot;roc&quot;>">{n}</p>
EOF
mk want/app/Card.boink <<'EOF'
<script lang="roc" component>
Props : { c : Counted, o : Other }

Other : { x : U64 }

show : Other -> Str
show = |o| o.x.to_str()
</script>

<script public lang="roc">
# What the card counts.
Counted : { count : U64 }
</script>

<p>{c.count}</p>
EOF
mk want/app/routes/Layout.boink <<'EOF'
<script lang="roc">
Model : { open : Bool }

init : Str -> Model
init = |_| { open: Bool.False }

tabs = []
</script>

<script public lang="roc">
shared = 1
</script>

<main>{@render children()}</main>
EOF
mk want/app/routes/about/Page.boink <<'EOF'
<script lang="roc">
import mobile.Mobile

screen : Mobile.Screen
screen = Mobile.sheet
</script>

<p>About</p>
EOF
mk want/app/Bad.boink <<'EOF'
<script lang="roc">
Model : {}

init! = |_, _| {}
</script>
<p>{unclosed</p>
EOF
mk want/lib/Shared.boink <<'EOF'
<script lang="roc">
Model : { rows : List(Row) }

init! = |_, _| { rows: [] }
</script>

<script public lang="roc">
first = |m| List.first(m.rows)

Row : { id : U64 }
</script>
EOF
mk want/md/Page.md <<'EOF'
---
title: Page
---
<script lang="roc">
Model : { n : I64 }

init! = |_, _| { n: 0 }
</script>

# Page

```
<script module lang="roc">
init! = |_, _| { n: 0 }
</script>
```
EOF
printf '<script lang="roc">\r\nModel : {}\r\n\r\ninit! = |_, _| {}\r\n</script>\r\n\r\n<script public lang="roc">\r\nk = 1\r\n</script>\r\n' > want/app/Crlf.boink
report() { # report WORD: the report of a run on t1
  cat <<EOF
t1/app/Bad.boink: init! to \`<script>\`; \`<script module>\` removed
t1/app/Card.boink: \`Card.\` taken from 1 name of its own; Counted to a new \`<script public>\`
t1/app/Counter.boink: init! to \`<script>\`; \`<script module>\` removed
t1/app/Crlf.boink: init! to \`<script>\`; \`<script module>\` is \`<script public>\`
t1/app/routes/Layout.boink: init, tabs to \`<script>\`; \`<script module>\` is \`<script public>\`
t1/app/routes/about/Page.boink: \`<script module>\` is the normal script
t1/lib/Shared.boink: init! to \`<script>\`; \`<script module>\` is \`<script public>\`; Row to \`<script public>\`
t1/md/Page.md: init! to \`<script>\`; \`<script module>\` removed
t1/err/Two.boink: not migrated: a second \`<script>\`.
t1/pkg: no app.roc here or above: 1 alias of its templates is private now. \`boink migrate --library\` keeps them public.
8 files $1: 4 without the export block, 3 with \`<script public>\`, 1 with a new \`<script public>\`, 0 other. 2 aliases of normal scripts are private.
EOF
}

cp -a in t1
got=$("$boink" migrate --check t1); status=$?
[ $status -eq 1 ] || bad "--check: exit $status, want 1"
diff -u <(report "would change") <(printf '%s\n' "$got") || bad "--check: the report differs"
diff -r in t1 >/dev/null || bad "--check wrote a file"
got=$("$boink" migrate t1); status=$?
[ $status -eq 0 ] || bad "exit $status, want 0"
diff -u <(report changed) <(printf '%s\n' "$got") || bad "the report differs"
diff -ru want t1 || bad "the tree differs"
[ -L t1/app/Shared.boink ] || bad "the link is no link now"
# A second run changes nothing.
cp -a t1 t2
got=$("$boink" migrate --check t2); status=$?
[ $status -eq 0 ] || bad "second --check: exit $status, want 0"
printf '%s\n' "$got" | grep -q '^0 files would change' || bad "second --check: $got"
(cd t2 && "$boink" migrate >/dev/null) || bad "a second run (no DIR) failed"
diff -ru t1 t2 || bad "a second run changed the tree"
# --library: the alias of a directory with no app.roc goes public.
"$boink" migrate --library t1/pkg >/dev/null || bad "--library failed"
printf '<script lang="roc" component>\nProps : { t : Tone }\n</script>\n\n<script public lang="roc">\nTone : [Hi, Lo]\n</script>\n' | diff -u - t1/pkg/Tone.boink || bad "--library: Tone.boink differs"
"$boink" migrate --nope t1 >/dev/null 2>&1; [ $? -eq 2 ] || bad "an unknown option: want exit 2"
exit $fail
