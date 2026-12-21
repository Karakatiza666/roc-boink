; Converted from tests/dvui/scripts/counter.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). The counter (examples/dvui/counter_l3/counter.roc), driven through the
; engine (phase 7). The law (tree dump == View.render_in) is checked after the mount and after
; every event.
(test "DVUI scripts/counter"
  (setup
    (app "examples/dvui/counter_l3/counter.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (only dvui dvui-walk (host expect html "<window title=\"Counter\" size=\"320 200\"><row pad=\"16\" gap=\"8\" align=\"center\"><button id=\"dec\">-</button><label font_size=\"24\" weight=\"700\">0</label><button id=\"inc\">+</button></row></window>"))
    (expect-text (css "label") "0")
    (click (css "button#inc"))
    ; TestHost: one hole (the label) per click (tests/unit/dvui/Counter.roc, evals 1).
    (expect-calls 1)
    (click (css "button#inc"))
    (click (css "button#dec"))
    (expect-calls 1)
    (expect-text (css "label") "1")
    (click (css "#dec"))
    (click (css "#dec"))
    (click (css "#dec"))
    (expect-text (css "label") "-2")
    (expect-count (css "button") 2)
    (expect-blocks 1)
    (only dvui dvui-walk (host expect started 0))
    (expect-law)))
