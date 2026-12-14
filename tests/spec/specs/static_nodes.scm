; Nodes that read no state (row MR2): tests/spec/static_tpl. An app with no state, a component
; whose only node is a static `<boink:title>`, and one whose only node is a `<boink:leave>` with
; a constant `when`: no template names a path, so boink writes no label table, and so no mask (a
; mask with no table around it is a broken promise of the debug check, which `expect-law` reads
; on the web). The title shows, and the guard is mounted: the close asks.
(test "static nodes: a static title and a constant leave guard keep the law"
  (setup
    (app "tests/spec/static_tpl/app.roc")
    (hosts native web))
  (steps
    (expect-text (test-id "text") "static")
    (expect-document-title "Greet")
    (expect-law)
    (close-window)
    (expect-held "close")
    (expect-law)))
