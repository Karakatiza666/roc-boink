; JF3 (J4): a field with no handler of its own keeps what the user typed, and nothing is
; delivered: the model keeps its value.
(test "hydration: a changed field with no handler keeps its text"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (fill (css "#quiet") "zz")
    (blur (css "#quiet"))
    (only web (host release-boot))
    (expect-value (css "#quiet") "zz")
    (expect-text (css "#log") "")
    (expect-text (css "#model") "Ada|hi|off|small|kiwi||q|")
    (expect-law)))
