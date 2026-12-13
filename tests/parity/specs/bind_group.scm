; DF4 (and BG, docs/BOINK_SCHEMA.md 16.9): `bind:group` on a radio group (static values and a
; `value={juice}` hole that boink reads and does not write to the DOM) and on a checkbox group.
; The render law holds at the mount, the model's radio and checkboxes are checked at the mount, a
; click writes the radio's value (or adds or removes the checkbox's value) through the group's
; handler, and a model write checks its radio. On the web and Blitz runners with one golden.
(test "bind:group on radios and checkboxes"
  (setup
    (app "tests/parity/forms/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (expect-law)
    (expect-checked (css "#drink-milk") true)
    (expect-checked (css "#drink-tea") false)
    (expect-checked (css "#drink-juice") false)
    (expect-text (css "#drink-model") "milk")
    (click (css "#drink-tea"))
    (expect-checked (css "#drink-tea") true)
    (expect-checked (css "#drink-milk") false)
    (expect-text (css "#drink-model") "tea")
    (click (css "#drink-juice"))
    (expect-checked (css "#drink-juice") true)
    (expect-checked (css "#drink-tea") false)
    (expect-text (css "#drink-model") "juice")
    (expect-law)
    (click (css "#pick-tea"))
    (expect-checked (css "#drink-tea") true)
    (expect-checked (css "#drink-juice") false)
    (expect-law)
    (expect-checked (css "#extra-ice") true)
    (expect-checked (css "#extra-salt") false)
    ; FM14: the list is in document order (salt, ice), not in the order of the checks.
    (click (css "#extra-salt"))
    (expect-checked (css "#extra-salt") true)
    (expect-text (css "#extras-model") "salt,ice")
    (click (css "#extra-ice"))
    (expect-checked (css "#extra-ice") false)
    (expect-text (css "#extras-model") "salt")
    (expect-law)))
