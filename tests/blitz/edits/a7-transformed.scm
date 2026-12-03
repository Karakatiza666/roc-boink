(test "a7-transformed"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#up" "abc"))
    (expect-value (css "#up") "ABC")
    (press "ArrowLeft")
    (only blitz (host type "#up" "x"))
    (expect-value (css "#up") "ABXC")
    (only blitz (host expect selection "#up" 3 3))
    (expect-law)))
