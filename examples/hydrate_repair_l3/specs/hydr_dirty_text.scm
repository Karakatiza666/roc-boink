; JF3 (J1, J2): a text field the user filled before the boot (as autofill does) keeps the text;
; after the first update its own `input` then `change` handlers get it, as for a user's edit.
(test "hydration: a filled text field keeps its text and is delivered"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (fill (css "#name") "Bo")
    (blur (css "#name"))
    (only web (host release-boot))
    (expect-value (css "#name") "Bo")
    (expect-text (css "#hello") "Hello, Bo!")
    (expect-text (css "#log") "i:name c:name")
    (expect-law)))
