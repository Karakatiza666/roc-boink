; Content written directly in a second boink-window is painted in that window. It stayed in
; the first window's document, unpainted.
(test "Blitz queue/direct_window"
  (setup
    (app "tests/blitz/queue/direct_window.roc")
    (hosts blitz))
  (steps
    (only blitz (host expect windows 3))
    (only blitz (host expect title "#third" "Three"))
    (only blitz (host expect ink "#direct" 20))
    (only blitz (host expect ink "#third" 20))
    (expect-css (css "#direct") color "rgb(200, 0, 0)")
    (expect-law)
    (click (css "#add"))
    (expect-text (css "#direct") "Direct 1")
    (expect-text (css "#some") "Counted")
    (only blitz (host expect ink "#some" 20))
    (expect-law)))
