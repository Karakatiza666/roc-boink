; RD1b (M2, M8, M9): a row at the front of a list that the view does not have. Matching is by
; place, so each row is repaired to the view's row one place on, and the last server row goes;
; the markers bound the list, so the nodes after it are adopted. The page ends as the view has it.
(test "hydration: an extra row at the front of a list"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#twins") "twins")
    (only web (host page-script "extraRow"))
    (only web (host release-boot))
    (expect-count (css "#rows li") 3)
    (expect-text (css "#rows") "a=b=c=")
    (expect-same-node (css "#twins") "twins")
    (only web (host expect-repairs 1))
    (only web (host expect-log "boink: hydration repaired removed li at #app>0>16>3"))
    (expect-law)))
