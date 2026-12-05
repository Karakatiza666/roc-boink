; Typed key events (row KE1, docs/RECIPES.md "Keyboard shortcuts"): tests/spec/keys_tpl. A
; key handler gets an `Html.KeyEvent`; every host applies the same key rule before the
; handler runs: a letter under a shortcut modifier comes in lower case, a non-Latin letter
; becomes the US letter of its `code`, the digit row gives its digit with Shift up, and
; punctuation and keys with no shortcut modifier stay as the layout gives them. A composing
; event is dropped (for the window subscription too), and AltGr clears `primary` and `alt` off Apple. With `:code` a runner
; sends the key text exactly as written, so "S" with no Shift is Caps Lock.
(test "keys: the key event and the host key rule"
  (setup
    (app "tests/spec/keys_tpl/app.roc")
    (hosts native web blitz))
  (steps
    (press (css "#in") "Primary+Shift+s")
    (expect-text (test-id "k") "s primary shift")
    (press (css "#in") "Primary+S" :code "KeyS")
    (expect-text (test-id "k") "s primary")
    (press (css "#in") "S" :code "KeyS")
    (expect-text (test-id "k") "S")
    (press (css "#in") "Primary+ы" :code "KeyS")
    (expect-text (test-id "k") "s primary")
    (press (css "#in") "ы" :code "KeyS")
    (expect-text (test-id "k") "ы")
    (press (css "#in") "Primary+z" :code "KeyW")
    (expect-text (test-id "k") "z primary")
    (press (css "#in") "Primary+&" :code "Digit1")
    (expect-text (test-id "k") "1 primary")
    (press (css "#in") "Primary+Shift+!" :code "Digit1")
    (expect-text (test-id "k") "! primary shift")
    (press (css "#in") "Primary+ñ" :code "Semicolon")
    (expect-text (test-id "k") "ñ primary")
    (press (css "#in") "Enter")
    (expect-text (test-id "enters") "enters 1")
    (press (css "#in") "Enter" :composing)
    (expect-text (test-id "enters") "enters 1")
    (press (css "#in") "Control+Alt+@" :code "KeyQ" :altgraph)
    (expect-text (test-id "k") "@")
    (press (css "#in") "Control+s")
    (expect-text (test-id "k") "s primary")
    (press (css "#in") "Meta+s")
    (expect-text (test-id "k") "s secondary")
    (expect-text (test-id "window") "window 1")
    (expect-law)))
