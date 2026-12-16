; Reporting maps and filters (row PF4, docs/TEMPLATES_DESIGN.md 4.5): tests/spec/edit_map_tpl.
; `rows = rows.map(f)` reports the changed rows with the mask of their changed fields: the engine
; calls the holes that read a changed field, in the changed rows, and no keys call runs (a key
; field that changed is the exception: the list reconciles in full). `keep_if` and `drop_if`
; report the removed rows: no hole call. `expect-calls` counts the hole and keys calls of the
; last action, on the web runner and on the Blitz driver alike.
(test "edit map: a map refreshes the holes of the changed fields of the changed rows"
  (setup
    (app "tests/spec/edit_map_tpl/app.roc")
    (hosts web blitz))
  (steps
    (expect-count (css ".row") 4)
    ; Two rows change `n`: their `n` holes only (the label holes and the keys hole stay).
    (click (css "#bump-even"))
    (expect-calls 2)
    (expect-text (css ".n" :nth 1) "1")
    (expect-text (css ".n" :nth 0) "0")
    (expect-law)
    ; map_with_index: one row, its label hole.
    (click (css "#mark-first"))
    (expect-calls 1)
    (expect-text (css ".l" :nth 0) "a!")
    (expect-law)
    ; A write of a field that no row reads calls the holes that read it, not the rows.
    (click (css "#other"))
    (expect-calls 1)
    (expect-law)
    ; A filter reports the removed row: no hole call.
    (click (css "#drop-b"))
    (expect-calls 0)
    (expect-count (css ".row") 3)
    (expect-text (css ".l" :nth 1) "c")
    (expect-law)
    (click (css "#keep-low"))
    (expect-calls 0)
    (expect-count (css ".row") 2)
    (expect-text (css ".l" :nth 1) "c")
    (expect-law)
    ; A change of the key field: the keys call and a full refresh.
    (click (css "#renumber"))
    (expect-count (css ".row") 2)
    (expect-text (css ".l" :nth 0) "a!")
    (expect-law)))
