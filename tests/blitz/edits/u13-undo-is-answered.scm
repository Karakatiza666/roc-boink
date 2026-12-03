(test "u13-undo-is-answered"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#up" "ab"))
    (press "ArrowLeft")
    (only blitz (host type "#up" "c"))
    (press "Control+z")
    (expect-value (css "#up") "AB")
    (press "Control+z")
    (expect-value (css "#up") "")
    (press "Control+Shift+Z")
    (expect-value (css "#up") "AB")
    (press "Control+Shift+Z")
    (expect-value (css "#up") "ACB")))
