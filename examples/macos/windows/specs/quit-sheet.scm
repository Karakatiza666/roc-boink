; A sheet on the window: a close waits, and a quit that asked the window (its text is not saved)
; waits until the sheet ends. The text is still not saved then, so the quit stops. Escape goes to
; the sheet, not to the popover behind it.
(test "Windows: a quit and a close wait for a sheet"
  (setup
    (app "examples/macos/windows/app.roc" macos))
  (steps
    (fill (label "Note") "Milk")
    (click (role button :name "Details"))
    (click (role button :name "New contact"))
    (press "Escape")
    (expect-count (role sheet :name "New contact") 0)
    (expect-count (role popover :name "Note details") 1)
    (press "Escape")
    (expect-count (role popover :name "Note details") 0)
    (click (role button :name "New contact"))
    (only macos
      (close-window)
      (expect-held "close"))
    (expect-visible (text "Close requests: 0, quit requests: 0"))
    (only macos
      (quit)
      (expect-quit waiting))
    (expect-visible (text "Close requests: 0, quit requests: 1"))
    (click (role button :name "Cancel"))
    (only macos
      (expect-quit canceled))
    (expect-law)))
