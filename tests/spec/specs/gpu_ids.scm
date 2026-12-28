; The numbers of GPU objects follow the order of the requests, on every host (IdsPage.roc): a
; tape holds command lists with these numbers. One call compiles three pipelines, the first one
; far longer than the others. The web unit test gpu_ids.test.mjs ends the compiles in the reverse
; order, which a spec cannot force.
(test "GPU numbers: in the order of the shapes, not of the compiles"
  (setup
    (app "tests/spec/gpu_ids.roc")
    (app "tests/spec/gpu_ids_dvui.roc" dvui)
    (hosts web blitz dvui))
  (steps
    (only dvui (host sim))
    (only dvui (host gpu-surface board 64 48))
    (click (css "#make"))
    (until 30000 (expect-text (css "#log") "numbers from the first: 0 1 2"))
    (expect-law)))
