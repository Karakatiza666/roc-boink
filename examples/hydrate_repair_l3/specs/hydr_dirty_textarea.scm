; JF3 (J1, J2): a textarea the user changed before the boot.
(test "hydration: a changed textarea keeps its text and is delivered"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (fill (css "#note") "yo")
    (blur (css "#note"))
    (only web (host release-boot))
    (expect-value (css "#note") "yo")
    (expect-text (css "#log") "i:note c:note")
    (expect-text (css "#model") "Ada|yo|off|small|kiwi||q|")
    (expect-law)))
