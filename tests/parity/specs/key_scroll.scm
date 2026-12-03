; KB4 (docs/BOINK_CONSOLIDATE.md): keys scroll the page and a scrolling box, the element that
; Tab focuses is scrolled into view, and a scrolling box with no focusable child is a Tab stop,
; as in Chromium. An arrow scrolls 40 px, Page Down, Space and Shift+Space 7/8 of the box or the
; viewport, Home and End to the start and the end; the keys go to the focused element's box, a
; text field and a button keep the keys they take (a one-line field passes Page Down on), and a
; key subscription that prevents a key stops its scroll. The element that Tab focuses is centred
; when it is out of view. The page is 4016 px tall in a viewport of 600 (it scrolls to 3416); #far is
; at 2008 to 2038. A box's offset is its scroll event's TOP. The keys with no focus, the box of
; the last click, each modifier, each control and the alignment rules: blitz-tests
; `keyboard_scroll` (Blitz patch 0061).
(test "KB4 keys scroll the page and a box; the focus is scrolled into view"
  (setup
    (app "tests/parity/keyscroll/app.roc")
    (bare)
    (hosts web blitz))
  (steps
    (size 800 600)
    ; The box with no focusable child is a Tab stop; the keys scroll it, not the page.
    (press (css "#a") "Tab")
    (expect-focused (css "#box"))
    (press "ArrowDown")
    (expect-text (css "#box-top") "box 40")
    (press "PageDown")
    (expect-text (css "#box-top") "box 127")
    (press "End")
    (expect-text (css "#box-top") "box 700")
    (press "Home")
    (expect-text (css "#box-top") "box 0")
    (press "Space")
    (expect-text (css "#box-top") "box 87")
    (press "Shift+Space")
    (expect-text (css "#box-top") "box 0")
    (expect-scroll 0 0)
    ; The box with buttons in it is no Tab stop; the keys on a button scroll it; Tab to the
    ; button at its end scrolls it into view.
    (press "Tab")
    (expect-focused (css "#in1"))
    (press "ArrowDown")
    (expect-text (css "#buttons-top") "buttons 40")
    (press "Tab")
    (expect-focused (css "#in2"))
    (expect-text (css "#buttons-top") "buttons 740")
    ; A one-line text field keeps the keys but Page Up and Page Down.
    (press "Tab")
    (expect-focused (css "#field"))
    (press "ArrowDown")
    (press "End")
    (press "Space")
    (expect-scroll 0 0)
    (press "PageDown")
    (expect-scroll 0 525)
    ; Tab to a button out of view above: it is centred, so the page goes back to the top;
    ; then to one below the fold.
    (press "Tab")
    (expect-focused (css "#guard"))
    (expect-scroll 0 0)
    (press "Tab")
    (expect-focused (css "#far"))
    (expect-scroll 0 1723)
    ; The keys on a button scroll the page, but Space, which presses it.
    (press "Home")
    (expect-scroll 0 0)
    (press "End")
    (expect-scroll 0 3416)
    (press "PageUp")
    (expect-scroll 0 2891)
    (press "ArrowUp")
    (expect-scroll 0 2851)
    (press "Space")
    (expect-scroll 0 2851)
    (press "Home")
    (expect-scroll 0 0)
    ; A key subscription that prevents ArrowDown and PageDown: they do not scroll; End does.
    (click (css "#guard"))
    (expect-text (css "#guard") "keys are prevented")
    (press "ArrowDown")
    (press "PageDown")
    (expect-scroll 0 0)
    (press "End")
    (expect-scroll 0 3416)
    (press "Home")
    (expect-scroll 0 0)
    (click (css "#guard"))
    (expect-text (css "#guard") "keys are not prevented")
    (press "ArrowDown")
    (expect-scroll 0 40)
    (expect-law)))
