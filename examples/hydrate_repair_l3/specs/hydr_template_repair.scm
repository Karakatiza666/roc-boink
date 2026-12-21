; HT1 (M2, M3, M7): a template's content is repaired as any element's children: an element the
; view does not have goes, an element of another tag is rebuilt. Only those two; the template is
; adopted. The repair lines count the content as the template's children (#app>0>24>2: the third node of its content).
(test "hydration: a template's content is repaired"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#tpl") "tpl")
    (only web (host page-script "templateOtherTag"))
    (only web (host page-script "templateExtra"))
    (only web (host release-boot))
    (expect-same-node (css "#tpl") "tpl")
    (only web (host expect-repairs 2))
    (only web (host expect-log "boink: hydration repaired rebuilt b at #app>0>24>0"))
    (only web (host expect-log "boink: hydration repaired removed i at #app>0>24>2"))
    (expect-count (css "#tpl > *") 0)
    (only web (host page-script "templateSame"))
    (expect-law)))
