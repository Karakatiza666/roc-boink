; tests/parity/specs/media_hide.scm on DVUI (`Dvui.on_scheme`, `Dvui.on_reduced_motion`), the
; same steps and texts.
(test "DVUI scripts/media_hide"
  (setup
    (app "tests/dvui/apps/scheme.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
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
