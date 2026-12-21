; JF3 (J1, J2): a checkbox the user checked before the boot stays checked; `input` then
; `change`, in HTML's order.
(test "hydration: a checked checkbox stays checked and is delivered"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (check (css "#agree"))
    (only web (host release-boot))
    (expect-checked (css "#agree") true)
    (expect-text (css "#log") "i:agree c:agree")
    (expect-text (css "#model") "Ada|hi|on|small|kiwi||q|")
    (expect-law)))
