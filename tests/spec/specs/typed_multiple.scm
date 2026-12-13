; FM10 (docs/BOINK_SCHEMA.md 28): `select multiple` on `List(t)` (tests/spec/multiple_tpl), web.
; Each option is selected when the list has its value; a change gives every chosen option in
; option order (the runtime sends the chosen places joined by ","). On a `select multiple`
; select-option toggles the option, as a Control-click does.
(test "FM10 select multiple"
  (setup
    (app "tests/spec/multiple_tpl/app.roc")
    (hosts web))
  (steps
    (expect-text (css "#plansm") "[Pro]")
    (select-option (css "#plans") "Team")
    (expect-text (css "#plansm") "[Pro, Team]")
    (select-option (css "#plans") "Free")
    (expect-text (css "#plansm") "[Free, Pro, Team]")
    (select-option (css "#plans") "Pro")
    (expect-text (css "#plansm") "[Free, Team]")
    (click (css "#all"))
    (expect-text (css "#plansm") "[Free, Pro, Team]")
    (select-option (css "#plans") "Free")
    (expect-text (css "#plansm") "[Pro, Team]")
    (select-option (css "#tags") "Old")
    (select-option (css "#tags") "New")
    (expect-text (css "#tagsm") "new,old")
    ; FM14: a checkbox group is in document order, also over an {#each}'s items (ids 3, 1, 2).
    (click (css "#sc"))
    (click (css "#sa"))
    (expect-text (css "#sizesm") "a,c")
    (click (css "#sb"))
    (expect-text (css "#sizesm") "a,b,c")
    (click (css "#t2"))
    (click (css "#t3"))
    (click (css "#t1"))
    (expect-text (css "#pickedm") "[3, 1, 2]")
    ; FM14: the form's note (an issue at "emial", which no field has) is in the law page between
    ; the bytes 6 and 7 and the check host takes it out: the law holds.
    (expect-law)))
