; JF3 (J3): after the delivery JF1's write-back holds: the handler takes the text upper-cased,
; and the field shows the model's value.
(test "hydration: a delivered edit the model transforms shows the model's value"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (fill (css "#shout") "abc")
    (blur (css "#shout"))
    (only web (host release-boot))
    (expect-value (css "#shout") "ABC")
    (expect-text (css "#log") "i:shout")
    (expect-text (css "#model") "Ada|hi|off|small|kiwi|ABC|q|")
    (expect-law)))
