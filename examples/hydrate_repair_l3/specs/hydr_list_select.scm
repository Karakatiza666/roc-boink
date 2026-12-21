; RD1b (M9): a list of options: its markers are in the select; the options are adopted, and a
; pick after the boot works.
(test "hydration: a list in a select"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#fruit option" :nth 2) "plum")
    (only web (host release-boot))
    (expect-same-node (css "#fruit option" :nth 2) "plum")
    (only web (host expect-repairs 0))
    (select-option (css "#fruit") "apple")
    (expect-text (css "#model") "Ada|hi|off|small|apple||q|")
    (expect-law)))
