; JF4: `|prevent` on a link's click handler: the handler runs and the link does not go to
; `#far` (3000 px down), so the page does not scroll.
(test "JF4 |prevent on a link: no navigation"
  (setup
    (app "tests/parity/mods/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (click (css "#link"))
    (expect-text (css "#clicks") "1")
    (expect-scroll 0 0)
    (expect-law)))
