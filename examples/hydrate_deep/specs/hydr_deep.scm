; PV9, D11 (RV5): the server renders a view built from data 600 elements deep, which is deeper
; than the 512 of the HTML parser and of the engine's template compiler. The browser's parser flattens
; the elements below 512, the engine leaves them out and the check build prints a "refused" line;
; hydration repairs the difference (93 repairs, no crash, no hang), the render law is broken by design
; (the static render has all 600 levels), and the page works: a new, shallow value mounts from data.
(test "hydration: a server tree deeper than 512 is repaired, not a crash"
  (setup
    (page "/hydrate_deep/?hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (only web (host expect-log "boink: refused the element nested deeper than 512 `div` (docs/RECIPES.md, \"XSS\")"))
    (only web (host expect-repairs 93))
    (expect-count (css "#deep div") 512)
    (expect-count (css "#bottom") 0)
    (click (css "#shallow"))
    (expect-count (css "#deep div") 9)
    (expect-text (css "#bottom") "bottom")))
