; Converted from tests/dvui/scripts/pages.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). examples/dvui/pages_l3: switch_on over a page union, Lens.case
; + focus_try, a component module mounted twice with focus_policy (batch 3A).
(test "DVUI scripts/pages"
  (setup
    (app "examples/dvui/pages_l3/app.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (expect-count (css "label.count") 0)
    (click (css "#counters"))
    (only dvui dvui-walk (host expect texts "label.count" "left: 0" "right: 0"))
    (click (css "button.inc" :nth 0))
    (click (css "button.inc" :nth 0))
    (click (css "button.inc" :nth 0))
    (click (css "button.inc" :nth 1))
    (click (css "button.inc" :nth 1))
    (only dvui dvui-walk (host expect texts "label.count" "left: 3" "right: 2"))
    (expect-text (css "#vetoes") "vetoes: 0")
    ; Sum 6 > 5: the parent's policy vetoes, both counters step back.
    (click (css "button.inc" :nth 1))
    (only dvui dvui-walk (host expect texts "label.count" "left: 2" "right: 2"))
    (expect-text (css "#vetoes") "vetoes: 1")
    (click (css "button.dec" :nth 0))
    (only dvui dvui-walk (host expect texts "label.count" "left: 1" "right: 2"))
    (click (css "#about"))
    (expect-count (css "label.count") 0)
    (click (css "#counters"))
    (only dvui dvui-walk (host expect texts "label.count" "left: 0" "right: 0"))
    (expect-law)))
