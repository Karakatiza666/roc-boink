; PV9, D11, FX3: the server renders a view built from data 600 elements deep. The server render and the
; engine both keep 512 levels (the cap of the element depth: the deeper elements are left out, and
; the check build prints a "refused" line), so the nodes agree. The browser's own HTML parser keeps 512 open elements
; in all and the page holds 5 around the value, so it flattens the last 5: hydration repairs
; those 5 and no more. The page works and a new, shallow value mounts from data.
(test "hydration: a server tree deeper than 512 is cut at 512 on both sides"
  (setup
    (page "/hydrate_deep_l3/?hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (only web (host expect-log "boink: refused the element nested deeper than 512 `div` (docs/RECIPES.md, \"XSS\")"))
    (only web (host expect-repairs 5))
    (expect-count (css "#deep div") 512)
    (expect-count (css "#bottom") 0)
    (click (css "#shallow"))
    (expect-count (css "#deep div") 9)
    (expect-text (css "#bottom") "bottom")))
