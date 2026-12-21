; The keyboard example (examples/keyboard_l3/app.roc; was tests/e2e/keyboard_test.roc). Document
; key subscriptions get the key events; an element's key handler runs and the event goes on
; to the document. "Stop listening" hides their `show` branches, so the listeners go away
; (no subscription, the count stays), and "Listen" mounts them again.
(test "keyboard: document key subscriptions and element key handlers"
  (setup
    (app "examples/keyboard_l3/app.roc")
    (hosts native web))
  (steps
    (press "s")
    (expect-text (css "#last-key") "Last key: s (KeyS)")
    (press "Escape")
    (expect-text (css "#keys-seen") "Keys seen: 2")
    (expect-text (css "#escapes") "Escapes: 1")
    (press (css "#typing") "a")
    (expect-text (css "#input-key") "Input key: a")
    (expect-text (css "#keys-seen") "Keys seen: 3")
    (press (css "#submitting") "Enter")
    (press (css "#submitting") "q")
    (expect-text (css "#submits") "Submits: 1")
    (click (css "#listen"))
    (expect-subs 0)
    (press "x")
    (expect-text (css "#keys-seen") "Keys seen: 5")
    (click (css "#listen"))
    (press "z")
    (expect-text (css "#keys-seen") "Keys seen: 6")
    (expect-law)))

; Parts adapted from Joy (niclas-ahden/joy, Apache-2.0; licenses/joy/), changed.
