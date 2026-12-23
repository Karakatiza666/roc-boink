; K3 (docs/LOAD_DESIGN.md 10): loads in native elements on macOS (examples/macos/loads_box): an
; `{#await}` inside a `box`, a `{@load}` beside the one child of a `box`, a `{@load}` and an
; `{#await}` inside a `text`. The node of a load is no view child.
(test "loads in a box and in a text on macOS"
  (setup
    (app "examples/macos/loads_box/app.roc" macos)
    (hosts macos))
  (steps
    (only macos (stub-http "u1" :url "/u/1" :status 200 :body "ann"))
    (only macos (stub-http "u2" :url "/u/2" :status 200 :body "bob"))
    (only macos (stub-http "u3" :url "/u/3" :status 200 :body "cy"))
    (only macos (stub-http "u4" :url "/u/4" :status 200 :body "di"))
    (only macos (stub-http "u5" :url "/u/5" :status 200 :body "eve"))
    (expect-count (text "boxed wait") 1)
    (expect-count (text "beside wait") 1)
    (only macos (run-effect 1))
    (only macos (run-effect 2))
    (only macos (run-effect 3))
    (only macos (run-effect 4))
    (expect-count (text "boxed ann") 1)
    (expect-count (text "beside bob") 1)
    (expect-count (text "inline cy") 1)
    (expect-count (text "di") 1)
    (click (role button :name "next"))
    (only macos (run-effect 5))
    (expect-count (text "boxed bob") 1)
    (expect-count (text "beside cy") 1)
    (expect-count (text "inline di") 1)
    (expect-count (text "eve") 1)
    (expect-law)))
