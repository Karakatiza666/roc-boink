; A failing spec, kept for its golden (hydrate_moved.verdict): after a keyed reorder the
; elements under #app are still the server's, but not in their order, so expect-hydrated
; fails although app.hydration.hydrated stays true. It kills a hydration step that reads
; only app.hydration and not the server nodes (scripts/spec-web.sh, DP0).
(test "hydrate: moved nodes are not the server's order"
  (setup
    (page "/hydrate_l3/")
    (hosts web))
  (steps
    (expect-hydrated)
    (click (css "#reverse"))
    (expect-hydrated)))
