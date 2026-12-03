; DF1 (docs/BOINK_CONSOLIDATE.md): `<select>`, with Chromium (Linux) as the reference, on the web
; and Blitz runners with the same lines (Blitz patch 0065 and the host's list, select.rs).
; `select-option` chooses by value or by label (Blitz: through the list, a click on the box,
; then on the row; the web: the step's script, which moves no focus). The closed select's keys
; move past disabled options and group labels (Page Up and Down three rows), a letter goes to
; the next option whose label starts with it; Space, Alt+ArrowDown and Alt+ArrowUp open the
; list (F4 too: blitz-tests `select_element`; the web runner has no F4), whose arrows move the
; active row and Enter chooses it. Escape and a press outside close it with no change when the
; keys moved nothing; after a move they choose the row the keys moved to, as Chromium does. Each
; change an `input`, then a `change`. A value no option has selects nothing (the value is "").
; Each opening of the list is followed by a closed-select key whose change shows the list closed.
(test "DF1 select elements"
  (setup
    (app "tests/parity/select/app.roc")
    (hosts web blitz))
  (steps
    (expect-value (css "#fruit") "a")
    (expect-visible (css "#fruit"))
    (expect-text (css "#fruitm") "a")
    ; Through the list, by value, then by label.
    (select-option (css "#fruit") "c")
    (expect-text (css "#fruitm") "c")
    (expect-value (css "#fruit") "c")
    (select-option (css "#fruit") "date")
    (expect-text (css "#fruitm") "d")
    ; The keys of the closed select, past the disabled banana.
    (press (css "#fruit") "Home")
    (expect-focused (css "#fruit"))
    (expect-text (css "#fruitm") "a")
    (press "ArrowDown")
    (expect-text (css "#fruitm") "c")
    (press "ArrowRight")
    (expect-text (css "#fruitm") "cr")
    (press "End")
    (expect-text (css "#fruitm") "d")
    (press "PageUp")
    (expect-text (css "#fruitm") "a")
    (press "PageDown")
    (expect-text (css "#fruitm") "cr")
    (press "ArrowUp")
    (expect-text (css "#fruitm") "c")
    ; Typeahead, one letter: the next option that starts with it, and again the one after
    ; (the same whether the second key comes within a second, as the same letter again, or
    ; later, as a new search: no step depends on the time between two keys). A word ("cr")
    ; needs its letters within a second: blitz-tests `select_element`, on its own clock.
    (press "Home")
    (press "c")
    (expect-text (css "#fruitm") "c")
    (press "c")
    (expect-text (css "#fruitm") "cr")
    ; A second after the last letter the search ends, so Space opens the list.
    (wait 1100)
    ; The list by keys: Space opens it, the arrows move, Enter chooses.
    (press "Space")
    (press "ArrowUp")
    (press "ArrowUp")
    (press "Enter")
    (expect-text (css "#fruitm") "a")
    (press "ArrowDown")
    (expect-text (css "#fruitm") "c")
    (expect-absent (css "#boink-select-list"))
    ; Escape with no move: no change.
    (press "Alt+ArrowDown")
    (press "Escape")
    (expect-text (css "#fruitm") "c")
    (press "ArrowDown")
    (expect-text (css "#fruitm") "cr")
    ; Escape after a move chooses the row the keys moved to.
    (press "Alt+ArrowUp")
    (press "ArrowDown")
    (press "Escape")
    (expect-text (css "#fruitm") "d")
    (press "Home")
    (expect-text (css "#fruitm") "a")
    ; A press outside closes the list with no change and reaches the page.
    (click (css "#fruit"))
    (click (css "#out"))
    (expect-text (css "#fruitm") "a")
    (expect-focused (css "#out"))
    (expect-absent (css "#boink-select-list"))
    ; Groups: the labels and the disabled group are passed over; input, then change.
    (press (css "#ev") "ArrowDown")
    (press "ArrowDown")
    (expect-text (css "#log") "input(r2) change(r2) input(d) change(d)")
    (press "ArrowDown")
    (expect-text (css "#log") "input(r2) change(r2) input(d) change(d)")
    (click (css "#clear"))
    (select-option (css "#ev") "r1")
    (expect-text (css "#log") "input(r1) change(r1)")
    (expect-value (css "#ev") "r1")
    (select-option (css "#ev") "red currant")
    (expect-value (css "#ev") "r2")
    ; A value no option has: nothing selected; ArrowUp does nothing, ArrowDown the first.
    (expect-value (css "#none") "")
    (expect-text (css "#nonem") "zz")
    (press (css "#none") "ArrowUp")
    (expect-text (css "#nonem") "zz")
    (press "ArrowDown")
    (expect-text (css "#nonem") "x")
    (expect-value (css "#none") "x")
    ; A disabled select.
    (expect-disabled (css "#dis") true)
    (expect-law)))
