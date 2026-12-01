; Calls of script functions beside a read that the scan of free names does not see
; (docs/TEMPLATES_DESIGN.md 5.5, DS1 and LX2): tests/spec/derived_hidden_tpl. Each hole reads the
; titles, so the write of `todos[].title` must refresh each of them. Web only: the check host
; applies the read sets.
(test "derived: a hidden read; a title write"
  (setup
    (app "tests/spec/derived_hidden_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#for") "dxA,B")
    (expect-text (css "#forlist") "11A,B")
    (expect-text (css "#arm") "dA,B")
    (expect-text (css "#line") "d# A,B")
    (expect-text (css "#in_for") "dyA,B")
    (expect-text (css "#in_arm") "A,B")
    (expect-text (css "#in_line") "d# A,B")
    (click (css "button" :nth 0))
    (expect-law)
    (expect-text (css "#for") "dxZ,B")
    (expect-text (css "#forlist") "11Z,B")
    (expect-text (css "#arm") "dZ,B")
    (expect-text (css "#line") "d# Z,B")
    (expect-text (css "#codes[title='d Z,B']") "a")
    (expect-text (css "#in_for") "dyZ,B")
    (expect-text (css "#in_arm") "Z,B")
    (expect-text (css "#in_line") "d# Z,B")))
