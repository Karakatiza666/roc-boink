; JF3 (J1, J2): a select the user changed before the boot keeps the option, and gets `change`.
(test "hydration: a changed select keeps its option and is delivered"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (select-option (css "#fruit") "plum")
    (only web (host release-boot))
    (expect-value (css "#fruit") "plum")
    (expect-text (css "#log") "c:fruit")
    (expect-text (css "#model") "Ada|hi|off|small|plum||q|")
    (expect-law)))
