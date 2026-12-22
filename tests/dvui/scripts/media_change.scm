; tests/parity/specs/media_change.scm on DVUI (`Dvui.on_scheme`, `Dvui.on_reduced_motion`), the
; same steps and texts.
(test "DVUI scripts/media_change"
  (setup
    (app "tests/dvui/apps/scheme.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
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
