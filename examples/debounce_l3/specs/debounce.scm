; The debounce example (examples/debounce_l3/app.roc; was tests/e2e/debounce_test.roc): each input
; starts the "search" timer again (`ctx.debounce!`, 200 ms), so three inputs run one search,
; with the last text; Cancel drops a waiting timer. The timer is on the test clock, so
; "nothing more happens" is an `advance` past its time and a check that nothing changed.
(test "Debounce: three inputs run one search with the last text; cancel drops the timer"
  (setup
    (app "examples/debounce_l3/app.roc")
    (hosts native web))
  (steps
    (fill (css "#search") "j")
    (fill (css "#search") "jo")
    (fill (css "#search") "joy")
    (advance 199)
    (expect-text (css "#searches") "searches: 0")
    (advance 1)
    (expect-text (css "#searches") "searches: 1")
    (expect-text (css "#searched") "searched for: joy")
    (advance 300)
    (expect-text (css "#searches") "searches: 1")
    (fill (css "#search") "joyx")
    (advance 200)
    (expect-text (css "#searches") "searches: 2")
    (expect-text (css "#searched") "searched for: joyx")
    (fill (css "#search") "joyxz")
    (click (css "#cancel"))
    (advance 400)
    (expect-text (css "#searches") "searches: 2")
    (expect-text (css "#searched") "searched for: joyx")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
