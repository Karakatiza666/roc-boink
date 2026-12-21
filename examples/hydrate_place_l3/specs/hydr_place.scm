; H5 (RV5, D14): the server render of a view built from data breaks the content model (a `div`
; in a `p`), so the browser's parser moves the `div`. The page works. The check build's repair
; lines of the nodes in the value end in ` in {@render} at Page.boink:18:19` (the `{@render`
; of #cm); the repairs next to the value (one before it, one after it) and the nesting line
; have no such end. A field the user filled in the value before the boot keeps its text.
(test "hydration: a repair in a view built from data names its {@render}"
  (setup
    (page "/hydrate_place_l3/?hold")
    (hosts web))
  (steps
    (only web (host page-script "besideOtherTag"))
    (only web (host page-script "afterOtherTag"))
    (fill (css "#vin") "kept")
    (only web (host release-boot))
    (only web (host expect-log "boink: hydration repaired rebuilt p at #app>0>1"))
    (only web (host expect-log "boink: hydration repaired created div at #app>0>2>0>1>0 in {@render} at Page.boink:18:19"))
    (only web (host expect-log "boink: hydration repaired removed div at #app>0>2>0>2 in {@render} at Page.boink:18:19"))
    (only web (host expect-log "boink: hydration repaired removed p at #app>0>2>0>2 in {@render} at Page.boink:18:19"))
    (only web (host expect-log "boink: hydration repaired rebuilt p at #app>0>3"))
    (only web (host expect-log "boink: broken promise: html nesting: at div > main > section > div > p, the view has <div>, the HTML parser gives nothing. A server render of this view does not hydrate as it is: use valid HTML nesting"))
    (only web (host expect-repairs 5))
    (expect-value (css "#vin") "kept")
    (expect-text (css "#moved") "first")
    (click (css "#next"))
    (expect-text (css "#moved") "second")
    (expect-promise "broken promise: html nesting: at div > main > section > div > p, the view has <div>, the HTML parser gives nothing. A server render of this view does not hydrate as it is: use valid HTML nesting")
    (expect-law)))
