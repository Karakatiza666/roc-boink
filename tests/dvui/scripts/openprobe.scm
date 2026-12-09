; OP2d: Desktop.open! of a target with a leading `-` starts nothing and is `OpenFailed` with the
; reason, in the simulation host too (xdg-open reads any leading `-` as an option and refuses
; `--`). A URL opens. notify-send's `--` is checked on the real host (tests/dvui/real, fsprobe).
(test "DVUI scripts/openprobe"
  (setup
    (app "tests/dvui/apps/openprobe.roc" dvui)
    (hosts dvui))
  (steps
    (only dvui (host sim))
    (click (css "#option"))
    (advance 1)
    (expect-text (css "#status") "open failed: a target with a leading - is not opened (xdg-open reads it as an option)")
    (click (css "#url"))
    (advance 1)
    (expect-text (css "#status") "open ok")
    (click (css "#notify"))
    (advance 1)
    (expect-text (css "#status") "notify ok")))
