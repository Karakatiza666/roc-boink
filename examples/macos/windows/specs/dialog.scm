; `<dialog>`: Return presses the first button, Escape the `Cancel` button or, without one, sends
; `close`; the alert shows a new text at once, and shortcuts behind it wait.
(test "Dialog: Return, Escape with and without a Cancel button, a new text"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (click (role button :name "Delete note"))
    (expect-count (role dialog :name "Delete Untitled?") 1)
    (expect-attr (role dialog :name "Delete Untitled?") "style" "warning")
    (press "Meta+n")
    (expect-visible (text "Answer: none. New notes: 0"))
    (press "Enter")
    (expect-absent (role dialog :name "Delete Untitled?"))
    (expect-visible (text "Answer: deleted. New notes: 0"))
    (press "Meta+n")
    (expect-visible (text "Answer: deleted. New notes: 1"))
    (click (role button :name "Delete note"))
    (press "Escape")
    (expect-absent (role dialog :name "Delete Untitled?"))
    (expect-visible (text "Answer: kept. New notes: 1"))
    ; No Cancel button: Escape sends `close`.
    (click (role button :name "About"))
    (expect-visible (text "Counted 0 times."))
    (press "Enter")
    (expect-visible (text "Counted 1 times."))
    (click (role button :name "Count"))
    (expect-visible (text "Counted 2 times."))
    (press "Escape")
    (expect-absent (role dialog :name "Notes"))
    (expect-visible (text "Answer: closed. New notes: 1"))
    (expect-law)))
