; tests/parity/specs/media_renew.scm on DVUI (`Dvui.on_scheme`, `Dvui.on_reduced_motion`), the
; same steps and texts.
(test "DVUI scripts/media_renew"
  (setup
    (app "tests/dvui/apps/scheme.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (click (css "#renew"))
    (expect-subs 2)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme light, motion no-preference")
    (scheme dark)
    (expect-text (css "#log") "scheme light, motion no-preference, scheme light, motion no-preference, scheme dark")
    (expect-law)))
