; tests/parity/specs/media_mount.scm on DVUI (`Dvui.on_scheme`, `Dvui.on_reduced_motion`), the
; same steps and texts.
(test "DVUI scripts/media_mount"
  (setup
    (app "tests/dvui/apps/scheme.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (expect-text (css "#scheme") "light")
    (expect-text (css "#motion") "no-preference")
    (expect-text (css "#log") "scheme light, motion no-preference")
    (expect-subs 2)
    (expect-law)))
