; Subscription lifetimes on examples/subs_l3/app.roc (was tests/e2e/subs_test.roc), on the test
; clock (every 50 ms). A subscription runs while its block is mounted: it stops when a
; `show` hides its branch, when a `switch` changes the branch, and when its `each` item is
; removed; each item ticks on its own item, also after the items move.
(test "subs: a subscription runs while its block is mounted"
  (setup
    (app "examples/subs_l3/app.roc")
    (hosts native web))
  (steps
    ; One subscription in each item, one in the show branch, one in switch branch "a".
    (expect-subs 4)
    (advance 50)
    (expect-text (css "#shown-ticks") "1")
    (expect-text (css "li" :nth 0) "a:1x")
    (click (css "#reverse"))
    (expect-text (css "li" :nth 0) "b:1x")
    (advance 50)
    (expect-text (css "li" :nth 0) "b:2x")
    (expect-text (css "li" :nth 1) "a:2x")
    ; show hides the branch: its subscription stops firing.
    (click (css "#toggle"))
    (expect-subs 3)
    (expect-text (css "#shown-ticks") "2")
    (advance 400)
    (expect-text (css "#shown-ticks") "2")
    (expect-text (css "li" :nth 0) "b:10x")
    ; switch to branch "b": the subscription of branch "a" stops.
    (click (css "#mode"))
    (expect-subs 2)
    (expect-text (css "#branch-ticks") "10")
    (advance 400)
    (expect-text (css "#branch-ticks") "10")
    ; Remove an item: its subscription stops.
    (click (css "li:nth-child(1) .del"))
    (expect-subs 1)
    (expect-text (css "li") "a:18x")
    ; show again: a new subscription, the count goes on.
    (click (css "#toggle"))
    (expect-subs 2)
    (advance 50)
    (expect-text (css "#shown-ticks") "3")
    (expect-law)))
