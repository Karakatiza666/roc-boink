; FX3: the browser starts with a view built from data 5,000 elements deep (it was a stack error in
; `start`). The cap of 512 keeps the start small: 512 levels mount, the rest is left out with a line,
; and the page works. The server's page has 600 levels (the build's own flags), so the hydration
; repairs the nodes that differ, and no more.
(test "hydration: a view 5,000 deep starts, cut at 512"
  (setup
    (page "/hydrate_deep_l3/?hold&d=5000")
    (hosts web))
  (steps
    (only web (host release-boot))
    (only web (host expect-log "boink: refused the element nested deeper than 512 `div` (docs/RECIPES.md, \"XSS\")"))
    (expect-count (css "#deep div") 512)
    (expect-count (css "#bottom") 0)
    (click (css "#shallow"))
    (expect-count (css "#deep div") 9)
    (expect-text (css "#bottom") "bottom")))
