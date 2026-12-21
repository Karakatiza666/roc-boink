# GPU desktop platform for Boink: shared brief for design and implementation agents

## Machine rules (from the user; apply to every agent, every command)

- Never write to /tmp (it is a tmpfs). Never use the session scratchpad under /tmp/claude-*.
  Temporary files go in `/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/` (already gitignored).
  Set `TMPDIR=/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/tmp` for builds, tests and scripts.
- Never run the machine out of memory. Run every compiler, build, test runner and long script in its own
  capped scope, one heavy job at a time:
  `systemd-run --user --scope --quiet -p MemoryMax=16G -p MemorySwapMax=0 timeout 600 <command>`
  If a job dies at its cap, report it as a finding. Never raise the cap, never run uncapped.
- Never run stress tests (e.g. Roc issue 11698 deep-nesting cases, `run-test-strategy-differential`, `run-test-eval`).
- Test drivers must have a step or time limit so an endless loop cannot grow memory.
- `roc run` may fail with "failed to start filesystem watching" (inotify limit); build then exec the binary instead.
- Do not commit. Do not push. The manager commits.

## Project

Repo: `/home/george/dev/Karakatiza666/roc-shpadoinkle`, branch `master` (the `gpu-platform` worktree was retired on 2026-11-19; everything is on `master`). Design-round scratch and the design stubs are under `.tmp/` of this checkout (`.tmp/design/`, `.tmp/tls-eval/work/`, `.tmp/sizes/`). Use `TMPDIR=/home/george/dev/Karakatiza666/roc-shpadoinkle/.tmp/tmp`. Another Claude session may also work in this checkout: check `git status` before editing, and never revert changes you did not make. Read `README.md` first,
then `docs/BOINK_SIGNALS.md` (design; sections 4, 5 and 6 matter most) and
`docs/BOINK_LAYERS_AND_TEMPLATES.md` (the three layers: platform / `packages/core` / `packages/html`).
Toolchain: `tools/zig/zig` (Zig 0.17.0), `tools/roc/roc` (Roc nightly-2026-11-30-67e986d, the Zig-based compiler; pinned 2026-12-04 (RN1); nightly-2026-11-15-f25da45 from 2026-11-20, nightly-2026-11-18-a520eed before, kept at `tools/roc-a520eed/roc`).
Roc syntax changed a lot in 2026: before reading or writing Roc, call the `roc-syntax` MCP tool
`get_roc_syntax` (load it with ToolSearch `select:mcp__roc-syntax__get_roc_syntax,mcp__roc-syntax__roc_check,mcp__roc-syntax__search_symbols`).

**Type-check with `tools/roc/roc check`, not the MCP `roc_check`**: the MCP tool runs an older compiler
(nightly-2026-10-14) and gives wrong answers for this repo. Use the MCP only for syntax reference.

The working tree may contain unrelated uncommitted changes from another session (build.zig, hostlib/alloc.zig,
examples/tasks_l3/app.roc, tests/alloc/, hostlib/test/). Never modify or revert them.

Boink today: a view is a value `View(Model)` built once; holes read the model; handlers are
continuations `Model -> Model` (no Msg, no update). The block platform lowers the view to templates and the
Zig host (wasm32) patches only changed DOM nodes. Effects: `packages/core/Ctx.roc` (callback effects with
replies `X -> (s -> s)`) and `packages/core/Await.roc` (experimental direct-style tasks: a task suspends in
place via JSPI and returns a write `s -> s` applied at the end). See `examples/tasks_l3/app.roc`, `examples/promises_l3/app.roc`,
`examples/await_l3/app.roc`, `examples/fetch_l3/app.roc`, `examples/subs_l3/app.roc`.

## The goal (the user's words, condensed)

A new Boink backend: a new platform layer (and possibly a new frontend package next to `packages/html`)
that renders the UI on the GPU with a Zig UI library. Candidates: **Gooey, Knots, DVUI** (a library
evaluation picks one; "nanoui"-style low-level libraries would make us implement too much). First target:
**desktop apps** (Linux first). Web via WASM is a bonus, not needed now.

Besides UI, the platform provides: **stdio**, **HTTP(S)**, and an implementation of **roc-websocket**
(`/home/george/dev/Karakatiza666/roc-websocket`, read its `README.md` and `DESIGN.md`; adapters for other
platforms are in sibling repos `roc-basic-cli-websocket`, `roc-basic-webserver-websocket`,
`roc-cloudflare-workers-websocket`).

The platform provides a **concurrency primitive**: the running app renders the UI, sends and waits for
several HTTP requests at once, and keeps several websocket connections permanently open, all at the same
time. The user wants the concurrency primitives as minimal, clean and convenient in a real app as possible.
Clever functional paradigms fitting Roc syntax and idioms are welcome; JavaScript-like primitives
(promises / async-await / Promise.all / race) are an acceptable floor.

The Boink core may be revised if needed to make it more general (e.g. not DOM-specific); such changes
must keep the existing block platform and HTML frontend working.

## Design documents

Design rounds write to `docs/gpu/`. Each agent writes only its own file(s) unless told otherwise.
