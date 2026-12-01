; The properties that `prop_of` and `bool_of` write (docs/RECIPES.md, "XSS"): tests/spec/props.
; Markup that runs writes the title. Web only: the native hosts have no such property.
(test "props: the state of a control, no markup and no script"
  (setup
    (app "tests/spec/props/app.roc")
    (hosts web))
  (steps
    (expect-count (css "#sinks b") 10)
    (expect-law)
    ; A flag whose name is an element's property keeps its children.
    (click (css "#bad"))
    (expect-count (css "#sinks b") 10)
    (expect-count (css "#flags b") 1)
    (expect-count (css "#sinks img") 0)
    (expect-count (css "#sinks [class]") 0)
    (expect-law)
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#bad"))
    (expect-law)
    (expect-count (css "#sinks b") 10)
    ; What the user changed, the model sets again: the property, not only the attribute.
    (fill (css "#input") "typed")
    (check (css "#check"))
    (uncheck (css "#check"))
    (select-option (css "#select") "b")
    (select-option (css "#select") "a")
    (click (css "#set"))
    (expect-value (css "#input") "b")
    (expect-checked (css "#check") true)
    (expect-value (css "#select") "b")
    (expect-count (css "#mixed:indeterminate") 1)
    (expect-law)
    (click (css "#set"))
    (expect-value (css "#input") "a")
    (expect-checked (css "#check") false)
    (expect-value (css "#select") "a")
    (expect-count (css "#mixed:indeterminate") 0)
    (expect-law)))
