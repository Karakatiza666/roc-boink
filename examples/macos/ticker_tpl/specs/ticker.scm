; `<boink:every ms="1000">` on the fake clock: one tick each second, one SUB record while it
; runs, none after Stop (an UNSUB), a new one after the second Stop (the `{#if}` again).
; `advance` fires the due ticks in time order and gives each its turn: 999 ms fire none,
; 1 more the first, 2500 more the 2nd and 3rd (at 2000 and 3000 ms).
(test "Ticker: every second, Stop, Stop again, Reset"
  (setup
    (app "examples/macos/ticker_tpl/app.roc" macos))
  (steps
    (expect-subs 1)
    (expect-text (css "text") "0")
    (advance 999)
    (expect-text (css "text") "0")
    (advance 1)
    (expect-text (css "text") "1")
    (advance 2500)
    (expect-text (css "text") "3")
    (expect-writes 2)
    (click (role button :name "Stop"))
    (expect-subs 0)
    (advance 5000)
    (expect-text (css "text") "3")
    (click (role button :name "Stop"))
    (expect-subs 1)
    (advance 1000)
    (expect-text (css "text") "4")
    (click (role button :name "Reset"))
    (expect-text (css "text") "0")
    (expect-law)))
