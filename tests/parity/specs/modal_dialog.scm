; DF6 (docs/BOINK_CONSOLIDATE.md): modal dialogs on the web and Blitz runners with the same
; lines, Chromium 156 as the reference (Blitz patch 0064). `show_modal!` moves the focus to the
; first element in the dialog that can take it (an `autofocus` one first) and makes the page
; inert: a click at the centre of #page lands on the backdrop, which is the dialog (it takes
; the focus), not on #under. Escape fires `cancel`, then `close`, and the focus goes back to
; the element that had it. After `close_modal!`, whose update removed `open` first (TC4), the
; page is not inert. A second modal opens over the first and Escape closes the top one; a
; `<form method="dialog">` closes its dialog. Tab stays in the modal (#after never gets the
; focus): a dialog with one field keeps it after two Tabs (Chromium stops once at its own UI,
; Blitz has none). A key subscription that prevents Escape keeps the dialog open, with no
; `cancel`. `:modal` matches and styles the page (#flag). The other rules (the focus order,
; a dialog removed from the page, the backdrop's colour, the paint and hit order): blitz-tests
; `modal_dialog`.
(test "DF6 modal dialogs"
  (setup
    (app "tests/parity/modal/app.roc")
    (hosts web blitz))
  (steps
    (size 800 600)
    (expect-count (css "dialog:modal") 0)
    (expect-visible (css "#flag"))
    (click (css "#open"))
    (expect-count (css "#d:modal") 1)
    (expect-absent (css "#flag"))
    (expect-focused (css "#closed"))
    ; The backdrop, over #under
    (click (css "#page"))
    (expect-focused (css "#d"))
    (expect-text (css "#under") "under 0")
    ; Escape: cancel, then close
    (press "Escape")
    (expect-text (css "#log") "open cancel close")
    (expect-count (css "dialog:modal") 0)
    (expect-visible (css "#flag"))
    (expect-focused (css "#open"))
    (expect-law)
    (click (css "#under"))
    (expect-text (css "#under") "under 1")
    ; TC4: close_modal! after the update removed `open`, then a second open
    (click (css "#open"))
    (expect-count (css "#d:modal") 1)
    (click (css "#closed"))
    (expect-count (css "dialog:modal") 0)
    (expect-focused (css "#open"))
    (expect-text (css "#log") "open cancel close open close")
    (expect-law)
    (click (css "#under"))
    (expect-text (css "#under") "under 2")
    ; A modal over a modal
    (click (css "#open"))
    (click (css "#open2"))
    (expect-count (css "dialog:modal") 2)
    (expect-focused (css "#y2"))
    (press "Escape")
    (expect-count (css "dialog:modal") 1)
    (expect-count (css "#d:modal") 1)
    (expect-focused (css "#open2"))
    ; The dialog's form closes it
    (click (css "#keep"))
    (expect-count (css "dialog:modal") 0)
    (expect-focused (css "#open"))
    (expect-text (css "#log") "open cancel close open close open close")
    (expect-law)
    ; Tab stays in the modal
    (click (css "#opent"))
    (expect-focused (css "#ti"))
    (press "Tab")
    (press "Tab")
    (expect-focused (css "#ti"))
    (expect-text (css "#pagefocus") "after focus 0")
    (press "Escape")
    (expect-count (css "dialog:modal") 0)
    (expect-focused (css "#opent"))
    ; A prevented Escape asks nothing
    (click (css "#hold"))
    (click (css "#open"))
    (press "Escape")
    (expect-count (css "#d:modal") 1)
    (expect-text (css "#log") "open cancel close open close open close open held")
    (click (css "#closed"))
    (expect-count (css "dialog:modal") 0)
    (expect-law)))
