; JF1 (behavior text, rules G1 to G5): `bind:group` on radios and on checkboxes. A radio is
; checked when the model has its value, and a click writes its value; a checkbox is checked when
; the model's list has its value, a check appends it at the end and an uncheck removes it (the
; list keeps the order in which the user checked the boxes). A model write from a button checks
; the boxes it names, and a handler around the radios that puts the size back (a refusal from
; elsewhere, after the radio's own handler wrote it) shows the whole group as the model has it
; (rule B, R2). The same for a tag union (`value={Small}`), a List of numbers, and one radio
; per item of an `{#each}` (`value={p.id}`) while the list is rotated, shrinks and grows. On the
; web and Blitz runners. It waits for boink's `bind:group` (the template
; does not compile until then): move it to tests/parity/specs/ when that lands.
(test "bind:group on radios and checkboxes"
  (setup
    (app "tests/parity/bind_group/app.roc")
    (hosts web blitz)
    (bare))
  (steps
    (expect-checked (css "#size-s") true)
    (click (css "#size-m"))
    (expect-checked (css "#size-s") false)
    (expect-checked (css "#size-m") true)
    (expect-text (css "#size-model") "m")
    (click (css "#large"))
    (expect-checked (css "#size-l") true)
    (expect-checked (css "#size-m") false)
    (expect-law)
    (click (css "#lock"))
    (click (css "#size-m"))
    (expect-text (css "#size-model") "s")
    (expect-checked (css "#size-s") true)
    (expect-checked (css "#size-m") false)
    (expect-checked (css "#size-l") false)
    (expect-law)
    (click (css "#rice"))
    (click (css "#beans"))
    (expect-text (css "#fillings") "rice,beans")
    (click (css "#rice"))
    (expect-text (css "#fillings") "beans")
    (expect-checked (css "#rice") false)
    (click (css "#rice"))
    (expect-text (css "#fillings") "beans,rice")
    (expect-law)
    (click (css "#cheese-only"))
    (expect-checked (css "#cheese") true)
    (expect-checked (css "#rice") false)
    (expect-checked (css "#beans") false)
    (expect-law)
    ; A tag union: `value={Small}`.
    (expect-checked (css "#cup-small") true)
    (click (css "#cup-large"))
    (expect-text (css "#cup-model") "large")
    (expect-checked (css "#cup-small") false)
    ; A List of numbers, in the order the boxes were checked.
    (click (css "#day-3"))
    (click (css "#day-1"))
    (expect-text (css "#days") "3,1")
    (click (css "#day-3"))
    (expect-text (css "#days") "1")
    (expect-law)
    ; One radio per item of an {#each}, `value={p.id}`: the model's item stays checked after the
    ; list is rotated, an item goes and an item comes; a click on a new item writes its id.
    (expect-checked (css "#pet-2") true)
    (click (css "#pets-rotate"))
    (expect-checked (css "#pet-2") true)
    (expect-checked (css "#pet-1") false)
    (click (css "#pet-1"))
    (expect-text (css "#pet-model") "1")
    (click (css "#pets-drop-cat"))
    (expect-text (css "#pet-model") "1")
    (expect-checked (css "#pet-2") false)
    (expect-checked (css "#pet-3") false)
    (click (css "#pets-add-emu"))
    (expect-checked (css "#pet-4") false)
    (click (css "#pet-4"))
    (expect-text (css "#pet-model") "4")
    (expect-checked (css "#pet-4") true)
    (expect-law)))
