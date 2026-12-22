; LD3, `Ctx.top` (docs/LOAD_DESIGN.md 6; tests/spec/top_tpl): a task that a row starts with
; `ctx.top()` reads and writes at the root block, so its writes after the row went land. The
; same task with `ctx.root()` is canceled at that write ("part gone"). The tasks that a top
; task starts (`io.run!`) and spawns (`Task.spawn!`) after its row went write at the root too.
; On DVUI and Blitz the first task starts before `sim` (record mode) and runs at `sim`.
; Blitz builds the web app on the Blitz platform.
(test "Ctx.top: a task of a row that went writes at the root"
  (setup
    (app "tests/spec/top_tpl/app.roc")
    (app "tests/dvui/apps/top_tpl/app.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (click (css "button.go-top"))
    (click (css "button.drop"))
    (only dvui blitz (host sim))
    (advance 200)
    (expect-text (css "#top") "landed twice")
    (click (css "#add"))
    (click (css "button.go-root"))
    (click (css "button.drop"))
    (advance 200)
    (expect-text (css "#root") "idle")
    (click (css "#add"))
    (click (css "button.go-parent"))
    (click (css "button.drop"))
    (advance 200)
    (expect-text (css "#run") "landed")
    (expect-text (css "#spawned") "landed")
    (only dvui blitz (host expect running 0))
    (expect-law)))
