; JF3 (J1, J2): a text field that has the focus at the boot keeps its text, its focus and its
; selection, and gets `input` only: its `change` comes when the user commits.
(test "hydration: a focused filled field keeps focus and selection, input only"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (fill (css "#name") "Bob")
    (only web (host expect selection "#name" 3 3))
    (only web (host release-boot))
    (expect-focused (css "#name"))
    (only web (host expect selection "#name" 3 3))
    (expect-value (css "#name") "Bob")
    (expect-text (css "#log") "i:name")
    (blur (css "#name"))
    (expect-text (css "#log") "i:name c:name")))
