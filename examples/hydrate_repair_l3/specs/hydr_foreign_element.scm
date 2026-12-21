; RD1b (M2, M6, M7): elements the view does not have (an extension's, here `ext-badge`) at the
; start, middle and end of #app's element and inside an adopted element, and before #app's view
; node, go; every server node around them and above them is adopted. One repair line each.
(test "hydration: a foreign element goes, its neighbours are adopted"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#top") "top")
    (mark-node (css "#hello") "hello")
    (mark-node (css "#name") "name")
    (mark-node (css "#count") "count")
    (only web (host page-script "foreignElement"))
    (only web (host release-boot))
    (expect-absent (css "ext-badge"))
    (expect-same-node (css "#top") "top")
    (expect-same-node (css "#hello") "hello")
    (expect-same-node (css "#name") "name")
    (expect-same-node (css "#count") "count")
    (only web (host expect-repairs 5))
    (only web (host expect-log "boink: hydration repaired removed ext-badge at #app>0>25"))
    (only web (host expect-log "boink: hydration repaired removed ext-badge at #app>0"))
    (only web (host expect-log "boink: hydration repaired removed ext-badge at #app>0>0"))
    (only web (host expect-log "boink: hydration repaired removed ext-badge at #app>0>1"))
    (only web (host expect-log "boink: hydration repaired removed ext-badge at #app>0>13>1"))
    (expect-law)
    (click (css "#inc"))
    (expect-text (css "#count") "1")))
