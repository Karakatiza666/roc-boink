; LD3, `Ctx.top` (docs/LOAD_DESIGN.md 6; tests/spec/top_tpl): a task that a row starts with
; `ctx.top()` reads and writes at the root block, so its writes after the row went land. The
; same task with `ctx.root()` is canceled at that write ("part gone"). The tasks that a top
; task starts (`io.run!`) and spawns (`Task.spawn!`) after its row went write at the root too.
; On DVUI and Blitz the first task starts before `sim` (record mode) and runs at `sim`.
; Blitz builds the web app on the Blitz platform. macOS has no record mode (`sim` does
; nothing) and no `Task.spawn!` (its app starts a second `io.run!`). The rows have one row
; at a time, so a role locator finds its button.
(test "Ctx.top: a task of a row that went writes at the root"
  (setup
    (app "tests/spec/top_tpl/app.roc")
    (app "tests/dvui/apps/top_tpl/app.roc" dvui)
    (app "tests/macos/top_tpl/app.roc" macos)
    (hosts web blitz dvui macos))
  (steps
    (click (role button :name "Top"))
    (click (role button :name "Drop"))
    (only dvui blitz macos (host sim))
    (advance 200)
    (expect-text (css "#top") "landed twice")
    (click (css "#add"))
    (click (role button :name "Root"))
    (click (role button :name "Drop"))
    (advance 200)
    (expect-text (css "#root") "idle")
    (click (css "#add"))
    (click (role button :name "Parent"))
    (click (role button :name "Drop"))
    (advance 200)
    (expect-text (css "#run") "landed")
    (expect-text (css "#spawned") "landed")
    (only dvui blitz macos (host expect running 0))
    (expect-law)))
