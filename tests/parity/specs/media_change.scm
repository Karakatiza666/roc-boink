; tests/parity/media/media_change.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and Blitz runners with the same lines. A change gives exactly one turn; the same value
; again gives none.
(test "Parity media_change"
  (setup
    (app "examples/scheme_l3/app.roc")
    (bare)
    (hosts web blitz))
  (steps
    (size 200 300)
    (expect-text (css "#log") "scheme light, motion no-preference")
    (scheme dark)
    (expect-text (css "#scheme") "dark")
    (expect-text (css "#log") "scheme light, motion no-preference, scheme dark")
    (scheme dark)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme dark")
    (scheme light)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme dark, scheme light")
    (motion reduce)
    (expect-text (css "#motion") "reduce")
    (expect-text (css "#log") "scheme light, motion no-preference, scheme dark, scheme light, motion reduce")
    (motion reduce)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme dark, scheme light, motion reduce")
    (motion no-preference)
    (expect-text (css "#motion") "no-preference")
    (expect-text (css "#log") "scheme light, motion no-preference, scheme dark, scheme light, motion reduce, motion no-preference")
    (expect-law)))
