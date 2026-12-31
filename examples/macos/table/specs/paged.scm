; A paged list (design 0010, mac-controls 3.19, step MC-S23): 1,000,000 places, of which the app
; holds one page of 100 people in a `Loaded` cache. The list has a row for each place; a place
; outside the page shows the placeholder "Loading". A scroll moves the rows in view: `onrange`
; keeps the first place, the load of that page starts, and its people replace the placeholders.
; The number of placeholders is not checked: the Mac mounts the rows in sight, and the Linux
; test host, with no layout, 50 rows or the rows of the `scroll` step.
(test "paged"
  (setup
    (app "examples/macos/table/app.roc" macos))
  (steps
    (stub-http "page0" :url "/people/0" :status 200 :body "Person")
    (click (role button :name "People"))
    (expect-visible (text "Loading page 0"))
    (only macos (expect-rows (role table :name "People") 1000000))
    (expect-visible (text "Loading" :nth 0))
    (expect-pending-effects 1)
    (run-effect 1)
    (expect-visible (text "Page 0"))
    (expect-visible (text "Person 3"))
    ; Far down: the rows in view are placeholders until page 5000 lands.
    (stub-http "page5000" :url "/people/5000" :status 200 :body "Person")
    (only macos (scroll (css "#people") 500010 10))
    (expect-visible (text "Loading page 5000"))
    (expect-absent (text "Person 3"))
    (expect-visible (text "Loading" :nth 0))
    (expect-pending-effects 1)
    (run-effect 2)
    (expect-visible (text "Page 5000"))
    (expect-visible (text "Person 500012"))
    (expect-absent (text "Loading"))
    (only macos (expect-rows (role table :name "People") 1000000))
    ; Back to the top: page 0 is still in the cache, no request.
    (only macos (scroll (css "#people") 0 10))
    (expect-visible (text "Person 3"))
    (expect-pending-effects 0)))
