(test "h2-no-handler"
  (setup
    (app "tests/blitz/edits/cases.roc")
    (hosts blitz))
  (steps
    (only blitz (host type "#mute" "ab"))
    (expect-value (css "#mute") "ab")
    (only blitz (host expect model-has "mute: \"\""))))
