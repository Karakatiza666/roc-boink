; RD1b (M3): a server element whose tag differs from the view's at its place is rebuilt, with
; what is under it; its siblings and its parent are adopted.
(test "hydration: an element of another tag is rebuilt"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#top") "top")
    (mark-node (css "#inc") "inc")
    (only web (host page-script "otherTag"))
    (only web (host release-boot))
    (expect-count (css "p#count") 1)
    (expect-absent (css "div#count"))
    (expect-same-node (css "#top") "top")
    (expect-same-node (css "#inc") "inc")
    (only web (host expect-repairs 1))
    (only web (host expect-log "boink: hydration repaired rebuilt p at #app>0>13"))
    (expect-law)
    (click (css "#inc"))
    (expect-text (css "#count") "1")))
