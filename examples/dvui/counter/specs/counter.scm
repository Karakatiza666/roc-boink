; Converted from examples/dvui/counter/counter.txt by scripts/spec-from-txt.py dvui
; (docs/DVUI_PARITY_DESIGN.md row DV14): the counter template (Counter.boink), built by boink.
; The counter template (examples/dvui/counter/Counter.boink): the steps and dumps of
; tests/dvui/scripts/counter.txt (examples/dvui/counter_l3/counter.roc). The law is checked
; after every event.
(test "DVUI template counter"
  (setup
    (app "examples/dvui/counter/app.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (only dvui dvui-walk (host expect html "<window title=\"Counter\" size=\"320 200\"><row pad=\"16\" gap=\"8\" align=\"center\"><button id=\"dec\">-</button><label font_size=\"24\" weight=\"700\">0</label><button id=\"inc\">+</button></row></window>"))
    (expect-text (css "label") "0")
    (click (css "button#inc"))
    ; One hole (the label) per click, as in the Dvui.roc counter.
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
