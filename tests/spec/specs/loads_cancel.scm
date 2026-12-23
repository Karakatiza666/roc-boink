; LD5 (docs/LOAD_DESIGN.md 10, step 8; tests/spec/loads_cancel): an `{#await}` on a load at the
; root of a component. A first load that is canceled shows the `{:catch}` part and stays so, also
; when the component goes and comes back: one request. `invalidate` sends the second, and the
; failed part stays until the answer comes.
(test "a canceled first load at a component root: 1 request, 2 after invalidate"
  (setup
    (app "tests/spec/loads_cancel/app.roc")
    (hosts web))
  (steps
    (stub-http "u1" :url "/u/1" :status 200 :body "ann" :after 100)
    (expect-request :url "/u/1" :method "GET" :count 0)
    (click (css "#show"))
    (expect-text (css "#card") "wait")
    (expect-request :url "/u/1" :method "GET" :count 1)
    (click (css "#cancel"))
    (expect-text (css "#card") "canceled")
    (advance 200)
    (expect-text (css "#card") "canceled")
    (click (css "#show"))
    (expect-count (css "#card") 0)
    (click (css "#show"))
    (expect-text (css "#card") "canceled")
    (advance 200)
    (expect-request :url "/u/1" :method "GET" :count 1)
    (click (css "#again"))
    ; the failed part stays until the answer comes (2.7)
    (expect-text (css "#card") "canceled")
    (expect-request :url "/u/1" :method "GET" :count 2)
    (advance 200)
    (expect-text (css "#card") "ann")
    (expect-request :url "/u/1" :method "GET" :count 2)
    (expect-law)))
