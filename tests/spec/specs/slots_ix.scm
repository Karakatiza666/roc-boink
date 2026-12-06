; The index of an each over a list in a slot argument (JF7 C6, C11) on the DVUI driver, which
; renders the view form: after a `|shape` write of the component (no kept item changes) the
; index mark of the each refreshes the index holes of the items that stay.
(test "slots_ix: the index in slot content after a shape write"
  (setup
    (app "tests/boink/target_dvui_slots_ix/app.roc" dvui)
    (hosts dvui))
  (steps
    (expect-count (text "0") 1)
    (expect-count (text "2") 1)
    (click (role button :name "cut"))
    (expect-count (text "0") 1)
    (expect-count (text "1") 1)
    (expect-count (text "2") 0)
    (expect-law)))
