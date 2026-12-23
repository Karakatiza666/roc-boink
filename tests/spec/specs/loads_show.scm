; LD5, a load in a `show` part, hidden at the start (docs/LOAD_DESIGN.md 2.7, 3.2; tests/dvui/apps/loads_show and its web
; twin tests/spec/loads_show). The node of the load is in each part of the `{#await}`, in the
; `{#if}`. The part goes while the load runs: the node is released, and the load goes on and fills
; the cache (`seen` reads it). Then no node keeps the entry loaded: an `invalidate` loads nothing.
; The part comes back: the stale entry loads again. Each request counts itself in the local store.
(test "a load in a show part: the node goes, the load goes on"
  (setup
    (app "tests/spec/loads_show/app.roc")
    (app "tests/dvui/apps/loads_show/app.roc" dvui)
    (seed 1)
    (hosts web dvui))
  (steps
    (only web (stub-http "u1" :url "/u/1" :status 200 :body "ann" :after 100))
    (only dvui (host route GET "/u/1" 200 "ann" 100))
    (expect-no-storage "n-u-1")
    (click (css "#toggle"))
    (expect-text (css "#part") "loading")
    (expect-storage "n-u-1" "1")
    (click (css "#toggle"))
    (expect-count (css "#part") 0)
    (expect-text (css "#seen") "loading")
    (advance 200)
    (expect-text (css "#seen") "ann")
    (only dvui (host expect running 0))
    (click (css "#stale"))
    (advance 200)
    (expect-storage "n-u-1" "1")
    (click (css "#toggle"))
    (expect-text (css "#part") "user: ann")
    (advance 200)
    (expect-storage "n-u-1" "2")
    (expect-text (css "#part") "user: ann")
    (only dvui (host expect running 0))
    (expect-law)))
