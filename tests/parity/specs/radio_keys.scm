; KB8 (docs/BOINK_CONSOLIDATE.md): radio button groups by the keyboard, with Chromium as the
; reference, on the web and Blitz runners with the same lines (Blitz patch 0062). A group is the
; radio buttons with the same name and form owner. Tab stops once per group: at its checked
; radio button, else at its first one (also with Shift+Tab, as in Chromium). An arrow key moves
; the focus to the next (Down, Right) or previous (Up, Left) radio button of the group, past the
; end to the first one, past a disabled one, and checks it with `click`, `input` and `change`;
; not with Ctrl. Radio buttons with no name are each a Tab stop. A radio button keeps the arrows
; when they move the selection; on one alone in its group they scroll the page (KB4's 40 px). RTL,
; hidden and `tabindex="-1"` radio buttons, Alt and Meta: blitz-tests `radio_group_keys`; the
; arrows with no other radio button that can take the focus, and the scroll into view of the one
; reached: blitz-tests `keyboard_scroll`.
(test "KB8 radio groups by the keyboard"
  (setup
    (app "tests/parity/radio/app.roc")
    (hosts web blitz))
  (steps
    (expect-text (css "#log") "none")
    ; None checked: Tab stops at the first, then leaves the group; Shift+Tab enters at the first.
    (press (css "#a") "Tab")
    (expect-focused (css "#r1"))
    (press "Tab")
    (expect-focused (css "#m"))
    (press "Shift+Tab")
    (expect-focused (css "#r1"))
    (expect-text (css "#log") "none")
    ; The arrows: the next radio button is focused and checked.
    (press "ArrowDown")
    (expect-focused (css "#r2"))
    (expect-text (css "#log") "r2.click r2.input(true) r2.change(true)")
    (expect-checked (css "#r2") true)
    (expect-checked (css "#r1") false)
    ; Past the last one to the first, and back.
    (press "ArrowRight")
    (press "ArrowDown")
    (expect-focused (css "#r1"))
    (expect-checked (css "#r1") true)
    (expect-checked (css "#r3") false)
    (press "ArrowUp")
    (expect-focused (css "#r3"))
    (press "ArrowLeft")
    (expect-focused (css "#r2"))
    (expect-checked (css "#r2") true)
    ; Shift does not matter; Ctrl does nothing.
    (press "Shift+ArrowDown")
    (expect-focused (css "#r3"))
    (click (css "#clear"))
    (press (css "#r3") "Control+ArrowDown")
    (expect-focused (css "#r3"))
    (expect-checked (css "#r3") true)
    (expect-text (css "#log") "none")
    ; A checked one: Tab stops at it alone, from both sides.
    (press (css "#a") "Tab")
    (expect-focused (css "#r3"))
    (press "Tab")
    (expect-focused (css "#m"))
    (press "Tab")
    (expect-focused (css "#h2"))
    (press "Shift+Tab")
    (press "Shift+Tab")
    (expect-focused (css "#r3"))
    ; No name: each radio button is a Tab stop.
    (press (css "#h2") "Tab")
    (expect-focused (css "#u1"))
    (press "Tab")
    (expect-focused (css "#u2"))
    (press "Shift+Tab")
    (expect-focused (css "#u1"))
    ; The same name in a form: another group, and checking in it leaves the first one's check.
    (press (css "#u2") "Tab")
    (expect-focused (css "#s1"))
    (press "ArrowDown")
    (expect-focused (css "#s2"))
    (expect-checked (css "#s2") true)
    (expect-checked (css "#r3") true)
    ; A disabled radio button is passed over.
    (press "Tab")
    (expect-focused (css "#k1"))
    (press "ArrowDown")
    (expect-focused (css "#k3"))
    (expect-text (css "#log") "s2.click s2.input(true) s2.change(true) k3.click k3.input(true) k3.change(true)")
    (press "ArrowUp")
    (expect-focused (css "#k1"))
    (press "Tab")
    (expect-focused (css "#z"))
    (press "Shift+Tab")
    (expect-focused (css "#k1"))
    ; The arrows on a radio button: kept in a group (they move the selection, the page stays),
    ; and on one alone in its group they scroll the page.
    (press (css "#r2") "ArrowDown")
    (expect-focused (css "#r3"))
    (expect-scroll 0 0)
    (press (css "#solo") "ArrowDown")
    (expect-focused (css "#solo"))
    (expect-scroll 0 40)
    (expect-law)))
