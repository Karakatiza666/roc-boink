; Task nodes (`<boink:effect>`) on the macOS platform and on the web: one spec, two twin apps
; (examples/macos/effects_tpl, examples/effects_tpl), one golden. Each task writes +1 at its
; start (a write at once) and +1 again at 1000 ms. Covered: a node at the top level, a node in
; each row, a row removed while its task runs (canceled: its late write is dropped), a key
; change (the old task canceled, a new one started), a node under `{#if}` closed and opened
; again, and 20 rows mounting at once.
(test "Effects: task nodes start at mount and are canceled when they go"
  (setup
    (app "examples/effects_tpl/app.roc")
    (app "examples/macos/effects_tpl/app.roc" macos))
  (steps
    (expect-text (css "text" :nth 0) "top1")
    (expect-text (css "text" :nth 1) "keyed1 gen0")
    (expect-text (css "text" :nth 2) "if1")
    (expect-text (css "text" :nth 3) "sum3 rows3")
    (expect-text (css "text" :nth 4) "a1 b1 c1")
    (advance 500)
    (click (role button :name "Hide b"))
    (click (role button :name "Rekey"))
    (expect-text (css "text" :nth 1) "keyed2 gen1")
    (click (role button :name "Toggle"))
    (advance 500)
    (expect-text (css "text" :nth 0) "top2")
    (expect-text (css "text" :nth 1) "keyed2 gen1")
    (expect-text (css "text" :nth 2) "if1")
    (expect-text (css "text" :nth 4) "a2 b1 c2")
    (click (role button :name "Toggle"))
    (expect-text (css "text" :nth 2) "if2")
    (advance 500)
    (expect-text (css "text" :nth 1) "keyed3 gen1")
    (click (role button :name "Hide b"))
    (expect-text (css "text" :nth 4) "a2 b2 c2")
    (click (role button :name "More"))
    (expect-text (css "text" :nth 3) "sum26 rows23")
    (advance 500)
    (expect-text (css "text" :nth 2) "if3")
    (expect-text (css "text" :nth 3) "sum26 rows23")
    (advance 500)
    (expect-text (css "text" :nth 3) "sum47 rows23")
    (expect-text (css "text" :nth 4) "a2 b3 c2")
    (expect-law)))
