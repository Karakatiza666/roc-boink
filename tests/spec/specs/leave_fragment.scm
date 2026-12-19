; A same-page fragment link under a guard (F1, B1; tests/spec/leave_tpl, platforms/web/www/router.js).
; The browser takes the link, and the router gives the new entry an index. A Path guard does not hold
; it, and does not hold the Back and Forward over it; it still holds a path push.
(test "leave: a fragment link under a Path guard"
  (setup
    (app "tests/spec/leave_tpl/app.roc")
    (hosts web))
  (steps
    (click (test-id "home"))
    (expect-current-location "/")
    (fill (test-id "draft") "x")
    (click (test-id "notes-link"))
    (expect-current-location "/#notes")
    (expect-text (test-id "held") "none")
    (click (test-id "about"))
    (expect-text (test-id "held") "push /about")
    (click (test-id "stay"))
    (expect-text (test-id "held") "none")
    (back)
    (expect-current-location "/")
    (expect-text (test-id "held") "none")
    (forward)
    (expect-current-location "/#notes")
    (expect-text (test-id "held") "none")
    (expect-law)))
