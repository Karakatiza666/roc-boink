; BL1: a block that is removed and mounted again has a new handle (the slot's index, a new generation). Its
; button takes events and its `storage` subscription (the persist node of "b") works. Each round hides the
; block and shows it again, then taps the button.
(test "Sync: a block mounted again takes events"
  (setup
    (app "examples/macos/sync_tpl/app.roc" macos))
  (steps
    (expect-visible (text "taps: 0"))
    (click (role button :name "Inner"))
    (expect-visible (text "taps: 1"))
    (click (role button :name "Hide inner"))
    (expect-absent (role button :name "Inner"))
    (click (role button :name "Show inner"))
    (click (role button :name "Inner"))
    (expect-visible (text "taps: 2"))
    (click (role button :name "Hide inner"))
    (click (role button :name "Show inner"))
    (click (role button :name "Hide inner"))
    (click (role button :name "Show inner"))
    (click (role button :name "Inner"))
    (expect-visible (text "taps: 3"))
    (click (role button :name "Set b"))
    (expect-visible (text "b: two"))
    (expect-storage "b" "two")
    (expect-law)))
