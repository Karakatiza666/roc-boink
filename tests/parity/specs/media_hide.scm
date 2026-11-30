; tests/parity/media/media_hide.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. A hidden node (View.show false) has no subscription: a
; change gives no turn. Shown again, its new subscriptions give one mount turn each, with the
; value of now.
(test "Parity media_hide"
  (setup
    (app "examples/scheme.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-subs 2)
    (click (css "#hide"))
    (expect-subs 0)
    (scheme dark)
    (expect-text (css "#scheme") "light")
    (expect-text (css "#log") "scheme light, motion no-preference")
    (click (css "#hide"))
    (expect-subs 2)
    (expect-text (css "#scheme") "dark")
    (expect-text (css "#log") "scheme light, motion no-preference, scheme dark, motion no-preference")
    (expect-law)))
