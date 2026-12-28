#!/usr/bin/env bash
# The paths that a plugin names stay in the app (zig/boink/src/plugin_path.zig). A Roc plugin
# only computes, so it must not get the bytes of a file outside the app: not by a dependency of
# its `transform`, not by an `import "file"` in the text that it gives, not by a link.
#
#   run.sh <boink> <roc> <work directory>        from the repo root (scripts/boink-test.sh)
#
# The app is <work>/app, and <work>/secret.txt is outside it. Page.up tells the plugin `probe`
# what to name: `dep: <path>` is a dependency, whose bytes it writes in a comment;
# `imp: <path>` is an `import "file"` whose text the page shows.
#
# | Case      | Page.up, or the change                     | Expected                             |
# |-----------|--------------------------------------------|--------------------------------------|
# | inside    | `dep:` and `imp:` of files of the app      | passes; the bytes are in the output  |
# | dep-out   | `dep: ../secret.txt`                       | PLUGIN PATH                          |
# | dep-abs   | `dep: <absolute path of secret.txt>`       | PLUGIN PATH                          |
# | dep-link  | `dep: link.txt`, a link to ../secret.txt   | PLUGIN PATH                          |
# | dep-dot   | `dep: .env`, `imp: .env`                   | PLUGIN PATH                          |
# | dot-link  | `dep: notes.txt`, a link to .env           | PLUGIN PATH                          |
# | claim-dot | Other.up, a link to .env                   | an error                             |
# | pkg-out   | the package `probe` imports ../../../secret.txt | PLUGIN PATH, no runner           |
# | pkg-link  | the package imports its link to secret.txt | PLUGIN PATH, no runner               |
# | pkg-sub   | sub/X.roc of the package imports ../data.txt | passes                             |
# | url-out   | a URL package in roc's cache imports ../../../../secret.txt | PLUGIN PATH, no runner |
# | url-path  | the URL package names a path package out of it | PLUGIN PATH, no runner           |
# | dep-old   | a stored `.deps` that names ../secret.txt  | PLUGIN PATH, then the next run passes |
# | imp-out   | `imp: ../secret.txt`                       | PLUGIN PATH                          |
# | imp-link  | `imp: link.txt`                            | PLUGIN PATH                          |
# | claim-out | Other.up, a link to a file outside the app | an error                             |
#
# .env has the text of secret.txt too.
# No case but `inside` leaves that text in a file of the app (.env aside).
set -u
boink=$1 roc=$2 work=$3
fail=0
app=$work/app
mkdir -p "$app/plugins/probe"
up=$(realpath --relative-to="$app" .)
echo TOPSECRET-7f3a > "$work/secret.txt"
echo INSIDE-DEP > "$app/ok.txt"
echo INSIDE-IMPORT > "$app/text.txt"
ln -s ../secret.txt "$app/link.txt"
cp "$work/secret.txt" "$app/.env"
ln -s .env "$app/notes.txt"

cat > "$app/Build.roc" <<EOF_ROC
app [build] {
	pf: platform "$up/platforms/plugin/main.roc",
	plugin: "$up/packages/plugin/main.roc",
	probe: "plugins/probe/main.roc",
}

import plugin.BoinkPlugin
import plugin.Build
import probe.Probe

build : Build
build = Build.{ plugins: [BoinkPlugin.use(Probe.plugin, {})] }
EOF_ROC

cat > "$app/plugins/probe/main.roc" <<EOF_ROC
package
	[Probe]
	{
		plugin: "../../$up/packages/plugin/main.roc",
	}
EOF_ROC

cat > "$app/plugins/probe/Probe.roc" <<'EOF_ROC'
import plugin.BoinkPlugin exposing [Config, Diag, Env, Input, Output, Plugin]

Probe :: [].{

	Options : {}

	plugin : Plugin(Options, Options)
	plugin = {
		name: "probe",
		version: "0.1.0",
		configure: configure,
		transform: transform,
	}
}

configure : Probe.Options, Env -> Try((Config, Probe.Options), Str)
configure = |opts, _env| Ok(({ claims: [".up"], virtual: [] }, opts))

named : Str, Str -> List(Str)
named = |text, key|
	text.split_on("\n").keep_if(|l| l.starts_with(key)).map(|l| l.replace_each(key, ""))

transform : Probe.Options, Input -> Try(Output, List(Diag))
transform = |_opts, input| {
	deps = named(input.text, "dep: ")
	seen = input.deps.map(|d| "<!-- ${d.text.trim()} -->\n")
	wanted = named(input.text, "imp: ").map(|p| "import \"${p}\" as shown : Str\n")
	shown = if wanted.is_empty() "none" else "{shown}"
	text = "<script lang=\"roc\">\nimport core.Ctx\n${Str.join_with(wanted, "")}\nModel : { n : I64 }\n\ninit! : Str, Ctx(Model) => Model\ninit! = |_flags, _ctx| { n: 0 }\n</script>\n\n${Str.join_with(seen, "")}<main>\n\t<p>${shown}</p>\n\t<p>{n}</p>\n</main>\n"
	Ok({ kind: Boink, text: text, runs: [], anchors: [], deps: deps })
}
EOF_ROC

cat > "$app/app.roc" <<EOF_ROC
app [Model, main] {
	core: "$up/packages/core/main.roc",
	html: "$up/packages/html/main.roc",
	pf: platform "$up/platforms/web/main.roc",
}

import core.App
import core.View
import core.Ctx
import core.Template
import Page

Model : Page.Model

main = App.{ init!, view, ops }

init! : Str, Ctx(Model) => Model
init! = |flags, ctx| Page.init!(flags, ctx)

view : View(Model)
view = Page.view

ops : (Template.Block -> Ctx(Model)), (Template.Block, View(Model) => {}) -> Template(Model)
ops = Page.ops
EOF_ROC

# check CASE: boink check of the app; the log has its messages.
check() {
	timeout 300 "$boink" check --roc="$roc" "$app/app.roc" > "$work/$1.log" 2>&1
}
say_bad() {
	echo "FAIL $1: $2"
	sed 's/^/    /' "$work/$1.log"
	fail=1
}
# The text of the secret in no file of the app and in no message (grep -r follows no link).
no_leak() {
	if grep -rqa --exclude=.env TOPSECRET "$app" "$work/$1.log"; then say_bad "$1" "the bytes of secret.txt are in the app or the log"; return 1; fi
}
# refused CASE TEXT...: the check fails, with each TEXT, and nothing leaks.
refused() {
	local c=$1 t
	shift
	if check "$c"; then say_bad "$c" "boink check passed; it must fail"; return; fi
	for t in "$@"; do
		if ! grep -qF -- "$t" "$work/$c.log"; then say_bad "$c" "no \"$t\" in the output"; return; fi
	done
	no_leak "$c" && echo "ok $c"
}

printf 'dep: ok.txt\nimp: text.txt\n' > "$app/Page.up"
# The second run gets the bytes of the dependency that the first run named.
if ! check inside || ! check inside; then
	say_bad inside "boink check failed"
elif ! grep -qF '<!-- INSIDE-DEP -->' "$app/.boink/app/Page.boink"; then
	say_bad inside "the plugin did not get the bytes of its dependency"
else
	echo "ok inside"
fi
rm -rf "$app/.boink/app/plugins/probe"

echo 'dep: ../secret.txt' > "$app/Page.up"
refused dep-out 'PLUGIN PATH' 'The plugin `probe` names the dependency `../secret.txt`' 'Page.up' 'is not inside the app directory'
# A second run reads no record of it.
refused dep-out 'PLUGIN PATH'
echo "dep: $(realpath "$work/secret.txt")" > "$app/Page.up"
refused dep-abs 'PLUGIN PATH' 'is an absolute path'
echo 'dep: link.txt' > "$app/Page.up"
refused dep-link 'PLUGIN PATH' '`link.txt`' 'leaves the app directory'

echo 'dep: .env' > "$app/Page.up"
refused dep-dot 'PLUGIN PATH' '`.env`' 'names a hidden file or directory'
echo 'imp: .env' > "$app/Page.up"
refused dep-dot 'PLUGIN PATH' 'imports the file `.env`' 'names a hidden file or directory'
echo 'dep: notes.txt' > "$app/Page.up"
refused dot-link 'PLUGIN PATH' '`notes.txt`' 'to a hidden file or directory'
echo 'imp: notes.txt' > "$app/Page.up"
refused dot-link 'PLUGIN PATH' 'imports the file `notes.txt`' 'to a hidden file or directory'

echo 'dep: ok.txt' > "$app/Page.up"
if ! check dep-old; then
	say_bad dep-old "boink check failed"
else
	echo '../secret.txt' > "$app/.boink/app/plugins/probe/Page.up.deps"
	refused dep-old 'PLUGIN PATH' '`../secret.txt`'
	if ! check dep-old; then say_bad dep-old "the run after the refusal failed"; else no_leak dep-old && echo "ok dep-old (the next run)"; fi
fi

echo 'imp: ../secret.txt' > "$app/Page.up"
refused imp-out 'PLUGIN PATH' 'makes a module that imports the file `../secret.txt`'
echo 'imp: link.txt' > "$app/Page.up"
refused imp-link 'PLUGIN PATH' 'imports the file `link.txt`' 'leaves the app directory'

# The file imports of the packages of the runner (moduleImport). A refusal stops the build
# before roc: there is no runner.
echo 'dep: ok.txt' > "$app/Page.up"
pkg=$app/plugins/probe
no_runner() {
	if [ -n "$(find "$app/.boink/app/runner" -name 'runner*' -type f 2>/dev/null)" ]; then say_bad "$1" "a runner was built"; fi
}
rm -rf "$app/.boink/app/runner"
echo 'import "../../../secret.txt" as s : Str' > "$pkg/Extra.roc"
refused pkg-out 'PLUGIN PATH' 'imports the file `../../../secret.txt` in Extra.roc' 'is not inside the package directory'
no_runner pkg-out
ln -s ../../../secret.txt "$pkg/link.txt"
echo 'import "link.txt" as s : Str' > "$pkg/Extra.roc"
refused pkg-link 'PLUGIN PATH' 'imports the file `link.txt` in Extra.roc' 'leaves the package directory'
no_runner pkg-link
rm "$pkg/link.txt" "$pkg/Extra.roc"
mkdir -p "$pkg/sub"
echo DATA > "$pkg/data.txt"
printf 'import "../data.txt" as d : Str\n\nX :: [].{}\n' > "$pkg/sub/X.roc"
if ! check pkg-sub; then say_bad pkg-sub "boink check failed"; else echo "ok pkg-sub"; fi
rm -rf "$pkg/sub" "$pkg/data.txt"

# A URL package is taken from roc's cache: a fake one there needs no download.
fake=$work/cache/roc/packages/FakeHash
mkdir -p "$fake"
cp "$app/Build.roc" "$work/Build.roc.had"
sed -i 's|^\tprobe: .*|&\n\tfake: "https://example.invalid/FakeHash.tar.zst",|' "$app/Build.roc"
rm -rf "$app/.boink/app/runner"
printf 'package\n\t[Fake]\n\t{}\n' > "$fake/main.roc"
echo 'import "../../../../secret.txt" as s : Str' > "$fake/Fake.roc"
XDG_CACHE_HOME=$(realpath "$work/cache") refused url-out 'PLUGIN PATH' 'imports the file `../../../../secret.txt` in Fake.roc' 'is not inside the package directory'
no_runner url-out
rm "$fake/Fake.roc"
printf 'package\n\t[]\n\t{\n\t\tother: "../../../../app/plugins/probe/main.roc",\n\t}\n' > "$fake/main.roc"
XDG_CACHE_HOME=$(realpath "$work/cache") refused url-path 'PLUGIN PATH' 'names the package `../../../../app/plugins/probe/main.roc`' 'is not inside the package directory'
no_runner url-path
cp "$work/Build.roc.had" "$app/Build.roc"

echo 'TOPSECRET-7f3a' > "$work/Other.up"
ln -s ../Other.up "$app/Other.up"
refused claim-out 'Other.up is a link that leaves the app directory'
rm "$app/Other.up"
ln -s .env "$app/Other.up"
refused claim-dot 'Other.up is a link to a hidden file or directory'

exit "$fail"
