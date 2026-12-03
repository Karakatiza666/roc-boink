(test "a1-accepted"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#no" "abc"))
    (expect-value (css "#no") "abc")
    (only blitz (host expect selection "#no" 3 3))
    (press "ArrowLeft")
    (only blitz (host type "#no" "y"))
    (expect-value (css "#no") "abyc")
    (only blitz (host expect selection "#no" 3 3))
    (expect-text (css "#m") "abyc||||||||||")
    (expect-law)))
