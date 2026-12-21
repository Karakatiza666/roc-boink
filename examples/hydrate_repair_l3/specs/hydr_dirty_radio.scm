; JF3 (J1, J2, J5): the user checked another radio of a group before the boot: it stays checked
; and gets `change`; the radio the server had checked is not delivered.
(test "hydration: a radio the user checked is delivered, the server's is not"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (click (css "#large"))
    (only web (host release-boot))
    (expect-checked (css "#large") true)
    (expect-checked (css "#small") false)
    (expect-text (css "#log") "c:large")
    (expect-text (css "#model") "Ada|hi|off|large|kiwi||q|")
    (expect-law)))
