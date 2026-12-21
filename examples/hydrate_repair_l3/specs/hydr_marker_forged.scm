; RD1b (M9): model text that holds the marker text, exactly and inside a longer string, in a text
; and in an attribute value: the page render escapes it, so it is text and no list boundary;
; hydration adopts every node.
(test "hydration: model text cannot forge a marker"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (expect-hydrated)
    (only web (host expect-repairs 0))
    (expect-text (css "#forged span" :nth 0) "<!--/boink:each-->")
    (expect-text (css "#forged span" :nth 1) "x<!--boink:each-->y")
    (expect-attr (css "#forged") "title" "<!--/boink:each-->")
    (expect-count (css "#forged span") 2)
    (expect-law)))
