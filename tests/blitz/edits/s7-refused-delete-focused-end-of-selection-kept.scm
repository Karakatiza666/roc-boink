(test "s7-refused-delete-focused-end-of-selection-kept"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (focus (css "#fix"))
    (press "End")
    (press "Shift+ArrowLeft")
    (press "Delete")
    (expect-value (css "#fix") "abc")
    (only blitz (host expect selection "#fix" 2 3))
    (press "Shift+ArrowLeft")
    (only blitz (host expect selection "#fix" 1 3))))
