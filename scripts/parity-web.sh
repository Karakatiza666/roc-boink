#!/usr/bin/env bash
# The web half of the animation parity check (docs/ANIMATION_DESIGN.md 8.2, step A3w):
# builds tests/parity/anim/anim_web.roc on the check host and runs tests/e2e/parity.mjs, which
# serves the page, runtime.js and the wasm itself (Playwright routing, no port) and steps
# the shared anim_*.txt scripts of tests/parity/anim/ in headless Chromium, then the dialog
# scripts of tests/parity/dialog/ (step A4) against their app, then the nest scripts of
# tests/parity/nest/ (A5 follow-up) against theirs, then the builtin scripts of
# tests/parity/builtin/ (A7) against theirs, then the flip scripts of tests/parity/flip/ (A8)
# against theirs, then the engines scripts of tests/parity/engines/ (E3) against theirs, then
# the frame scripts of tests/parity/frame/ (A9) against theirs, then the ui scripts of
# tests/parity/ui/ (A10) against theirs, then the todos scripts of tests/parity/todos/ (A10)
# against examples/todomvc and examples/todomvc_tpl, then the media scripts of
# tests/parity/media/ against examples/scheme.roc.
# Usage: parity-web.sh <roc> <opt>. Run from the repo root after zig build (the platform
# host). Builds into build/parity-<opt>/.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
roc=$(cd "$(dirname "$1")" && pwd)/$(basename "$1")
opt=$2
cd "$root"
export TMPDIR=$root/.tmp/tmp
mkdir -p "$TMPDIR"
pw="$root/tools/playwright/node_modules"
[ -x "$pw/.bin/playwright" ] || { echo "Playwright not found in tools/. Run scripts/fetch-tools.sh (needs npm)." >&2; exit 1; }
out=build/parity-$opt/anim.wasm
scripts/roc-build-app.sh "$roc" "$opt" tests/parity/anim/anim_web.roc "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=240000 timeout 300 node tests/e2e/parity.mjs "$out" || exit 1
# The dialog scripts of step A4 (docs/ANIMATION_DESIGN.md 8) against their own app.
# PARITY_DIALOG_DIR: another directory with dialog_web.roc and dialog_*.txt (drafts).
dialog_dir=${PARITY_DIALOG_DIR:-tests/parity/dialog}
dialog=("$dialog_dir"/dialog_*.txt)
[ -f "${dialog[0]}" ] && [ -f "$dialog_dir/dialog_web.roc" ] || { echo "parity web: no dialog app and scripts in $dialog_dir" >&2; exit 1; }
out=build/parity-$opt/dialog.wasm
scripts/roc-build-app.sh "$roc" "$opt" "$dialog_dir/dialog_web.roc" "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${dialog[@]}" || exit 1
# The nest scripts of the A5 follow-up (docs/ANIMATION_DESIGN.md 8.4) against their own app.
# PARITY_NEST_DIR: another directory with nest_web.roc and nest_*.txt (drafts).
nest_dir=${PARITY_NEST_DIR:-tests/parity/nest}
nest=("$nest_dir"/nest_*.txt)
[ -f "${nest[0]}" ] && [ -f "$nest_dir/nest_web.roc" ] || { echo "parity web: no nest app and scripts in $nest_dir" >&2; exit 1; }
out=build/parity-$opt/nest.wasm
scripts/roc-build-app.sh "$roc" "$opt" "$nest_dir/nest_web.roc" "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${nest[@]}" || exit 1
# The builtin scripts of step A7 (docs/ANIMATION_DESIGN.md 8.5) against their own app.
# PARITY_BUILTIN_DIR: another directory with builtin_web.roc and builtin_*.txt (drafts).
builtin_dir=${PARITY_BUILTIN_DIR:-tests/parity/builtin}
builtin=("$builtin_dir"/builtin_*.txt)
[ -f "${builtin[0]}" ] && [ -f "$builtin_dir/builtin_web.roc" ] || { echo "parity web: no builtin app and scripts in $builtin_dir" >&2; exit 1; }
out=build/parity-$opt/builtin.wasm
scripts/roc-build-app.sh "$roc" "$opt" "$builtin_dir/builtin_web.roc" "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${builtin[@]}" || exit 1
# The flip scripts of step A8 (docs/ANIMATION_DESIGN.md 8.6) against their own app.
# PARITY_FLIP_DIR: another directory with flip_web.roc and flip_*.txt (drafts).
flip_dir=${PARITY_FLIP_DIR:-tests/parity/flip}
flip=("$flip_dir"/flip_*.txt)
[ -f "${flip[0]}" ] && [ -f "$flip_dir/flip_web.roc" ] || { echo "parity web: no flip app and scripts in $flip_dir" >&2; exit 1; }
out=build/parity-$opt/flip.wasm
scripts/roc-build-app.sh "$roc" "$opt" "$flip_dir/flip_web.roc" "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${flip[@]}" || exit 1
# The engines scripts of step E3 (docs/ANIMATION_ENGINES.md 13): html.Anim's built-ins (Roc on the
# generic `keyframes` kind) and two user functions, held to the values of builtin_*.txt and flip_*.txt.
# PARITY_ENGINES_DIR: another directory with engines_web.roc and engines_*.txt (drafts).
engines_dir=${PARITY_ENGINES_DIR:-tests/parity/engines}
engines=("$engines_dir"/engines_*.txt)
[ -f "${engines[0]}" ] && [ -f "$engines_dir/engines_web.roc" ] || { echo "parity web: no engines app and scripts in $engines_dir" >&2; exit 1; }
out=build/parity-$opt/engines.wasm
scripts/roc-build-app.sh "$roc" "$opt" "$engines_dir/engines_web.roc" "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${engines[@]}" || exit 1
# The frame scripts of step A9 (docs/ANIMATION_DESIGN.md 8.7) against their own app.
# PARITY_FRAME_DIR: another directory with frame_web.roc and frame_*.txt (drafts).
frame_dir=${PARITY_FRAME_DIR:-tests/parity/frame}
frame=("$frame_dir"/frame_*.txt)
[ -f "${frame[0]}" ] && [ -f "$frame_dir/frame_web.roc" ] || { echo "parity web: no frame app and scripts in $frame_dir" >&2; exit 1; }
out=build/parity-$opt/frame.wasm
scripts/roc-build-app.sh "$roc" "$opt" "$frame_dir/frame_web.roc" "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${frame[@]}" || exit 1
# The ui scripts of step A10 (docs/ANIMATION_DESIGN.md 8.8): the motion of packages/ui.
# PARITY_UI_DIR: another directory with ui_web.roc and ui_*.txt (drafts).
ui_dir=${PARITY_UI_DIR:-tests/parity/ui}
ui=("$ui_dir"/ui_*.txt)
[ -f "${ui[0]}" ] && [ -f "$ui_dir/ui_web.roc" ] || { echo "parity web: no ui app and scripts in $ui_dir" >&2; exit 1; }
out=build/parity-$opt/ui.wasm
scripts/roc-build-app.sh "$roc" "$opt" "$ui_dir/ui_web.roc" "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${ui[@]}" || exit 1
# The todos scripts of step A10 against the L3 TodoMVC (`Html.animate(Anim.flip({}))` on its todos).
# PARITY_TODOS_DIR: another directory of todos_*.txt (drafts).
todos_dir=${PARITY_TODOS_DIR:-tests/parity/todos}
todos=("$todos_dir"/todos_*.txt)
[ -f "${todos[0]}" ] || { echo "parity web: no todos scripts in $todos_dir" >&2; exit 1; }
out=build/parity-$opt/todos.wasm
scripts/roc-build-app.sh "$roc" "$opt" examples/todomvc/app.roc "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${todos[@]}" || exit 1
# The same todos scripts against the template TodoMVC (`animate:flip` on the <li> of TodoMvc.boink).
out=build/parity-$opt/todos_tpl.wasm
scripts/roc-build-app.sh "$roc" "$opt" examples/todomvc_tpl/app.roc "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${todos[@]}" || exit 1
# The media scripts (docs/COLOR_SCHEME_DESIGN.md 8) against examples/scheme.roc.
# PARITY_MEDIA_DIR: another directory of media_*.txt (drafts).
media_dir=${PARITY_MEDIA_DIR:-tests/parity/media}
media=("$media_dir"/media_*.txt)
[ -f "${media[0]}" ] || { echo "parity web: no media scripts in $media_dir" >&2; exit 1; }
out=build/parity-$opt/scheme.wasm
scripts/roc-build-app.sh "$roc" "$opt" examples/scheme.roc "$out" || exit 1
BOINK_PLAYWRIGHT="$pw/playwright/index.mjs" PLAYWRIGHT_BROWSERS_PATH="$root/tools/ms-playwright" \
  PARITY_LIMIT_MS=120000 timeout 150 node tests/e2e/parity.mjs "$out" "${media[@]}"
