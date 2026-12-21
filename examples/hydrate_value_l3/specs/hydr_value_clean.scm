; H2 (RV5, PV9): a recursive view 32 levels deep (65 elements) and a list of 5,000 elements, built
; from data. The server render holds them (made at build time, scripts/spec-web.sh --build); the
; browser adopts every server node with no repair (each claim waits at most 5 s: the time limit),
; a field filled before the boot keeps its text, a new value mounts from data, and the render law
; holds.
(test "hydration: a deep tree and 5,000 elements from data are adopted"
  (setup
    (page "/hydrate_value_l3/?hold")
    (hosts web))
  (steps
    (fill (css "#vin") "kept")
    (only web (host release-boot))
    (expect-hydrated)
    (only web (host expect-repairs 0))
    (expect-value (css "#vin") "kept")
    (expect-count (css "#deep li") 33)
    (expect-count (css "#deep li.leaf") 1)
    (expect-count (css "#wide li") 5000)
    (expect-text (css "#wide li:last-child") "4999")
    (click (css "#next"))
    (expect-text (css "#moved") "second")
    (click (css "#deeper"))
    (expect-count (css "#deep li") 34)
    (click (css "#fewer"))
    (expect-count (css "#wide li") 4999)
    (expect-law)))
