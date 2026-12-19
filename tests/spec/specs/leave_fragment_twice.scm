; The same fragment link twice (F1): the browser replaces the entry, so the index stays. A
; Fragment guard that comes later holds the Back over it, and `stay` and `proceed` end on the
; right entries. A typed address equal to the present one changes nothing.
(test "leave: the same fragment link twice keeps the index"
  (setup
    (app "tests/spec/leave_tpl/app.roc")
    (hosts web))
  (steps
    (click (test-id "home"))
    (click (test-id "about"))
    (expect-current-location "/about")
    (click (test-id "notes-link"))
    (expect-current-location "/about#notes")
    (click (test-id "notes-link"))
    (only web (host set-hash "notes"))
    (expect-current-location "/about#notes")
    (click (test-id "anchors"))
    (back)
    (expect-text (test-id "held") "pop /about")
    (expect-current-location "/about#notes")
    (click (test-id "stay"))
    (expect-text (test-id "held") "none")
    (expect-current-location "/about#notes")
    (back)
    (expect-text (test-id "held") "pop /about")
    (click (test-id "proceed"))
    (expect-current-location "/about")
    (expect-text (test-id "held") "none")
    (back)
    (expect-text (test-id "held") "pop /")
    (click (test-id "proceed"))
    (expect-current-location "/")
    (expect-law)))
