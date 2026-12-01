; An animated list in a form with a field `parentNode` (tests/spec/clobber_walk): a walk over the
; parents that reads the field never ends, and then no step ends in the time of the page.
(test "clobber_walk: the walk over the parents ends"
  (setup
    (app "tests/spec/clobber_walk/app.roc")
    (hosts web))
  (steps
    (click (css "#turn"))
    (expect-text (css "ul") "cba")
    (advance 60)
    (click (css "#turn"))
    (expect-text (css "ul") "abc")
    (expect-law)))
