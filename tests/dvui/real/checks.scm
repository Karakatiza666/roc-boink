; Converted from tests/dvui/real/checks.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). examples/dvui/checks_l3/checks.roc on the real host (phase 12): a
; check canceled by typing (in its request), a check that passes, submit waiting with `when!`
; for the checks, then the POST.
(test "DVUI real/checks"
  (setup
    (app "examples/dvui/checks_l3/checks.roc" dvui)
    (args "@BASE@/c")
    (hosts dvui))
  (steps
    (only dvui (host real))
    (fill (css "row.field text_input" :nth 0) "al")
    (only dvui
      (host fire "row.field text_input" focus "false" @0)
      (host expect texts "row.field" "checking..." "" ""))
    (wait 100)
    (fill (css "row.field text_input" :nth 0) "ali")
    (only dvui
      (host expect texts "row.field" "" "" "")
      (until 1000 (host expect running 0))
      (host fire "row.field text_input" focus "false" @0)
      (until 3000 (host expect texts "row.field" "ok" "" "")))
    (click (css "button"))
    (only dvui (host expect texts "row.field" "ok" "required" "required"))
    (expect-text (css "column") "okrequiredrequiredSubmitIdle")
    (fill (css "row.field text_input" :nth 1) "a@b.c")
    (fill (css "row.field text_input" :nth 2) "x")
    (click (css "button"))
    (expect-text (css "column") "okchecking...checking...SubmitWaiting")
    (until 3000 (expect-text (css "column") "okokokSubmitSent"))
    (only dvui (host expect running 0))))
