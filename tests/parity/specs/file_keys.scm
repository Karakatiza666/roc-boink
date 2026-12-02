; KB1 (docs/BOINK_CONSOLIDATE.md): Enter and Space on a focused <input type=file> click it, as in
; Chromium, so its click handler runs and the host opens the file chooser (the click's default
; action; the spec hosts open none, the Blitz window check `files` presses the keys and gets the
; chooser's file). Enter clicks at the keydown, Space at the keyup; Shift keeps the click, Ctrl
; does not. A key subscription that prevents the keys stops the click, and a file input that the
; model disables takes none. Each Space modifier but Shift, a held key and a Space released on
; another element: blitz-tests `file_input_keyboard` (Blitz patch 0055).
(test "KB1 Enter and Space on a focused file input"
  (setup
    (app "tests/parity/filekeys/app.roc")
    (hosts web blitz))
  (steps
    (press (css "#pick") "Enter")
    (expect-text (css "#clicks") "clicks 1")
    (expect-focused (css "#pick"))
    (press "Space")
    (expect-text (css "#clicks") "clicks 2")
    (press "Shift+Enter")
    (press "Shift+Space")
    (expect-text (css "#clicks") "clicks 4")
    (press "Control+Enter")
    (press "a")
    (press "Escape")
    (expect-text (css "#clicks") "clicks 4")
    ; A key subscription that prevents Enter and Space: no click.
    (click (css "#guard"))
    (expect-text (css "#guard") "keys are prevented")
    (press (css "#pick") "Enter")
    (expect-text (css "#said") "prevented")
    (press "Space")
    (expect-text (css "#clicks") "clicks 4")
    (click (css "#guard"))
    (press (css "#pick") "Enter")
    (expect-text (css "#clicks") "clicks 5")
    ; Disabled by the model while it has the focus: the keys do nothing.
    (press (css "#maybe") "Enter")
    (expect-text (css "#maybe-clicks") "maybe 1")
    (press "l")
    (expect-disabled (css "#maybe") true)
    (press "Enter")
    (press "Space")
    (expect-text (css "#maybe-clicks") "maybe 1")
    (expect-text (css "#clicks") "clicks 5")
    (expect-law)))
