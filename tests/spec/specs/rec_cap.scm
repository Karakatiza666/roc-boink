; H2 (docs/STATEFUL_RECURSION_DESIGN.md D8): a chain 80 levels deep, under an `{#each}`, so the
; root render has one env entry. The page shows 64 levels and then the cap element, which names the
; place, and the hydration repairs nothing. A toggle near the cap still works.
(test "recursion: the depth cap shows 64 levels and names the place"
  (setup
    (page "/rec_cap/?d=80&hold")
    (hosts web))
  (steps
    (only web (host release-boot))
    (expect-hydrated)
    (only web (host expect-repairs 0))
    (expect-count (css "#cap li") 64)
    (expect-count (css "#cap template") 1)
    (expect-attr (css "#cap template") data-boink-cap "depth cap 64 reached at TreeNode.boink:13:50")
    (expect-law)
    (click (css "#cap li[data-depth='62'] > button.t"))
    (expect-count (css "#cap li") 63)
    (click (css "#cap li[data-depth='62'] > button.t"))
    (expect-count (css "#cap li") 64)
    (expect-law)))
