; JF3 (J7): two changed fields are delivered in document order, each once, in the task of the
; first update; the one with the focus gets `input` only.
(test "hydration: two changed fields are delivered in document order"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (fill (css "#note") "yo")
    (fill (css "#name") "Bo")
    (focus (css "#note"))
    (only web (host release-boot))
    (expect-text (css "#log") "i:name c:name i:note")
    (expect-text (css "#model") "Bo|yo|off|small|kiwi||q|")
    (expect-focused (css "#note"))
    (expect-law)))
