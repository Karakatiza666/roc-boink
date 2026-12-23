; LD5, `ctx.top().at(..)` in a handler (docs/LOAD_DESIGN.md 4.1; tests/spec/top_at): the rows are a
; stored list, so the `ctx` of a row is a zoom on its item. boink lowers `ctx.top()` on the root's
; `Ctx`, never on the zoom: the task of a row writes at the root, also after its row went. Through
; the zoom, its write would read the row with the root env ("stale each index").
; On DVUI and Blitz the first tasks start before `sim` (record mode) and run at `sim`. Blitz
; builds the web app on the Blitz platform; macOS has no record mode (`sim` does nothing).
(test "ctx.top().at: a task of a stored row that went writes at the root"
  (setup
    (app "tests/spec/top_at/app.roc")
    (app "tests/dvui/apps/top_at/app.roc" dvui)
    (app "tests/macos/top_at/app.roc" macos)
    (hosts web blitz dvui macos))
  (steps
    (click (role button :name "Save 1"))
    (click (role button :name "Drop 1"))
    (only dvui blitz macos (host sim))
    (advance 200)
    (expect-text (css "#log") "row1")
    (click (css "#add"))
    (click (role button :name "Save 2"))
    (click (role button :name "Save 3"))
    (click (role button :name "Drop 2"))
    (advance 200)
    (expect-text (css "#log") "row1 row2 row3")
    (expect-count (role button :name "Save 3") 1)
    (only dvui blitz macos (host expect running 0))
    (expect-law)))
