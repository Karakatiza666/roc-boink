; JF1 (behavior text, rules L1 and L2): a `<select bind:value>` whose options come from an
; `{#each}` shows the model's option at the mount, after options are added, moved or come later
; than the value, and after a pick that the select's own handler refuses or transforms. A model
; value that no option has selects none (HTML 4.10.7: the value setter; the select's value is
; ""). On the web and Blitz runners (Blitz's select since DF1).
(test "select over each shows the model's option"
  (setup
    (app "tests/parity/forms/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (expect-value (css "#fruit") "kiwi")
    (expect-text (css "#fruit-model") "kiwi")
    (expect-law)
    (click (css "#add-first"))
    (expect-value (css "#fruit") "kiwi")
    (click (css "#rotate"))
    (expect-value (css "#fruit") "kiwi")
    (click (css "#pick-plum"))
    (expect-value (css "#fruit") "plum")
    ; A value with no option yet: no option is selected; the option that comes later is.
    (click (css "#pick-grape"))
    (expect-value (css "#fruit") "")
    (click (css "#add-grape"))
    (expect-value (css "#fruit") "grape")
    (expect-law)
    ; A user's pick goes to the model.
    (select-option (css "#fruit") "apple")
    (expect-text (css "#fruit-model") "apple")
    (expect-value (css "#fixed") "apple")
    ; A pick that the select's own change handler transforms: the model's option.
    (select-option (css "#shift") "kiwi")
    (expect-text (css "#fruit-model") "plum")
    (expect-value (css "#shift") "plum")
    ; A pick that the select's own change handler refuses: the model's option again.
    (click (css "#lock"))
    (press (css "#fixed") "ArrowDown")
    (expect-text (css "#fruit-model") "plum")
    (expect-value (css "#fixed") "plum")
    (expect-law)))
