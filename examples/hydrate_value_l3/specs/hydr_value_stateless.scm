; H3, H4 (RV5, PV5, PV8, D8): a view built from data has no state. Its handler is left out and the
; check build prints one line for it; its `javascript:` URL is refused with a line; the page works
; (a click on the handler does nothing, the other button still writes). The text of the
; handler (`onclick left out: ...`) is a name no browser knows, so nothing is attached.
(test "hydration: a handler in a view from data is left out, with a line"
  (setup
    (page "/hydrate_value_l3/?hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (only web (host expect-log "boink: refused the attribute name `onclick left out: {@render} has no state` (docs/RECIPES.md, \"XSS\")"))
    (only web (host expect-log "boink: refused a javascript: URL in href (docs/RECIPES.md, \"XSS\"): javascript:alert(1)"))
    (only web (host expect-log "boink: refused the attribute name `script left out: {@render} does not take a script` (docs/RECIPES.md, \"XSS\")"))
    (only web (host expect-repairs 0))
    (expect-hydrated)
    (expect-count (css "#hbtn") 1)
    (expect-count (css "#hscript, #value script") 0)
    (expect-document-title "Boink hydration of a view built from data")
    (expect-count (css "#hlink[href]") 0)
    (click (css "#hbtn"))
    (click (css "#hlink"))
    (expect-text (css "#moved") "first")
    (click (css "#next"))
    (expect-text (css "#moved") "second")
    (expect-law)))
