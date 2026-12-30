; Shortcuts, `|outside` and the window facts on the Blitz host (web-apis 3.8, 3.9):
; tests/spec/blitz_keys_tpl. A shortcut with no modifier does nothing in a text field. A
; press inside the menu keeps it; a press elsewhere closes it.
(test "Blitz: shortcuts, a press outside and the window facts"
  (setup
    (app "tests/spec/blitz_keys_tpl/app.roc")
    (hosts blitz))
  (steps
    (expect-text (test-id "facts") "focused yes, visible yes")
    (press (css "#in") "Primary+k")
    (press (css "#in") "Primary+Shift+P" :code "KeyP")
    (press (css "#in") "x")
    (press (css "#elsewhere") "x")
    (press (css "#elsewhere") "Primary+Shift+k" :code "KeyK")
    (expect-text (test-id "log") "log mod+k mod+shift+p x")
    (click (css "#item"))
    (expect-count (css "#menu") 1)
    (click (css "#elsewhere"))
    (expect-count (css "#menu") 0)
    (expect-law)))
