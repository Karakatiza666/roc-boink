; HT1 (M3): a template rebuilt from the view (the server has another tag at its place) gets its
; children in its content, as a fresh mount builds it.
(test "hydration: a rebuilt template has its content"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#top") "top")
    (only web (host page-script "templateRebuilt"))
    (only web (host release-boot))
    (expect-absent (css "div#tpl"))
    (expect-same-node (css "#top") "top")
    (only web (host expect-repairs 1))
    (only web (host expect-log "boink: hydration repaired rebuilt template at #app>0>24"))
    (expect-count (css "#tpl > *") 0)
    (only web (host page-script "templateSame"))
    (expect-law)))
