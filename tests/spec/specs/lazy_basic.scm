; The lazy `{#each}` (WN3, docs/GUIDE.md "Lazy lists"): tests/spec/lazy/app.roc, three lists of 100 rows
; with `initial: 7` and no overscan, in boxes of 7 rows of 24 px, so that a host with a layout (web)
; and a host without (native: places [0, initial)) mount the same rows and give one golden.
; `scroll` puts place FIRST at the top of the box (the slice of FIRST and COUNT on a host with no
; layout); `expect-range` reads the rows in view; the status text comes from `onrange`, and `#fires`
; counts the events (one for each distinct range: a write of `fires` does not fire another). The
; buttons call `ctx.scroll_to!` with an index and with keys; `#odd` is a `keep_if` list, in which the
; row with the key 7 is at place 3. The row that holds the focus stays mounted when it is scrolled out.
(test "lazy: the rows in view, scroll, scroll_to! and the focus pin"
  (setup
    (app "tests/spec/lazy/app.roc")
    (hosts native web blitz))
  (steps
    (expect-count (css "#box .row") 7)
    (expect-count (css "#odd .row") 7)
    (expect-range (css "#box") 0 7 100)
    (expect-text (css "#status") "1 to 7 of 100, pin -")
    (expect-text (css "#fires") "1")
    (scroll (css "#box") 10 7)
    (expect-range (css "#box") 10 17 100)
    (expect-count (css "#box .row") 7)
    (expect-text (css "#box .row" :nth 0) "row 10")
    (expect-text (css "#status") "11 to 17 of 100, pin -")
    (expect-text (css "#fires") "2")
    (expect-law)
    (click (css "#to50"))
    (expect-range (css "#box") 50 57 100)
    (expect-text (css "#box .row" :nth 0) "row 50")
    (expect-text (css "#fires") "3")
    (click (css "#to-key30"))
    (expect-range (css "#box") 30 37 100)
    (expect-text (css "#fires") "4")
    (click (css "#to-key7"))
    (expect-range (css "#odd") 3 10 50)
    (expect-text (css "#odd .row" :nth 0) "row 7")
    (expect-text (css "#fires") "4")
    (expect-law)
    ; The focus pin: the runners with a layout (web, Blitz; a host with no layout has no focus of a row to keep).
    (only web blitz (scroll (css "#box") 0 7))
    (only web blitz (focus (css "#box #r2 .note")))
    (only web blitz (fill (css "#box #r2 .note") "abc"))
    (only web blitz (scroll (css "#box") 20 7))
    (only web blitz (expect-range (css "#box") 20 27 100))
    (only web blitz (expect-count (css "#box #r2") 1))
    (only web blitz (expect-count (css "#box .row") 8))
    (only web blitz (expect-text (css "#status") "21 to 27 of 100, pin 2"))
    (only web blitz (expect-value (css "#box #r2 .note") "abc"))
    (only web blitz (expect-law))
    (only web blitz (scroll (css "#box") 0 7))
    (only web blitz (expect-count (css "#box .row") 7))
    (only web blitz (expect-value (css "#box #r2 .note") "abc"))
    (only web blitz (expect-law))))
