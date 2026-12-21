; RD1b (M1, M3): an element whose static id differs from the view's is rebuilt.
(test "hydration: an element with another static id is rebuilt"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#model") "model")
    (only web (host page-script "otherId"))
    (only web (host release-boot))
    (expect-absent (css "#logx"))
    (expect-count (css "#log") 1)
    (expect-same-node (css "#model") "model")
    (only web (host expect-repairs 1))
    (only web (host expect-log "boink: hydration repaired rebuilt p at #app>0>14"))
    (expect-law)))
