; A check host skips the render law while the view is behind the frame loop
; (tests/spec/frame_write/rows.roc): a scroll of the lazy list updates the page between two labeled
; refreshes, and that update reports no broken law.
(test "frame write: no render law while the view is behind"
  (setup
    (app "tests/spec/frame_write/rows.roc")
    (hosts web))
  (steps
    (advance 16)
    (wait 10)
    (advance 16)
    (wait 10)
    (until 20 (expect-text (css "#turns") "turns 1"))
    (advance 200)
    (wait 10)
    (click (css "#start"))
    (advance 16)
    (wait 10)
    (advance 16)
    (wait 10)
    (advance 16)
    (wait 10)
    (expect-text (css "#turns") "turns 1")
    (scroll (css "#box") 10 7)
    (expect-range (css "#box") 10 17 100)
    (expect-text (css "#turns") "turns 1")
    (expect-law)))
