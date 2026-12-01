; The runtime on forms whose fields have the names of the properties it would read
; (tests/spec/clobber_dom): the mount, each write, the moves, the animations, the events and the
; render law. The locators name no form: the spec runner reads their properties by name. Web
; only: named properties are of a page.
(test "clobber_dom: a form's field takes the place of nothing"
  (setup
    (app "tests/spec/clobber_dom/app.roc")
    (hosts web))
  (steps
    (expect-law)
    ; The writes of a hole, a flag, a property, a refused URL and a style.
    (click (css "#hot"))
    (expect-text (css "#end") "65 hot, parentNode: abc")
    (expect-law)
    (click (css "#hot"))
    (expect-text (css "#end") "0 hot, parentNode: abc")
    (expect-law)
    ; The lists in a form.
    (click (css "#rows"))
    (expect-text (css "#end") "0 hot, parentNode: cba")
    (expect-law)
    (advance 60)
    (click (css "#less"))
    (expect-text (css "#end") "0 hot, parentNode: ca")
    (expect-law)
    (click (css "#more"))
    (expect-text (css "#end") "0 hot, parentNode: abc")
    (expect-law)
    ; The forms move.
    (click (css "#order"))
    (expect-text (css "#end") "0 hot, __boinkClone: abc")
    (expect-law)
    (advance 60)
    ; A leave that a new mount ends, then one that ends.
    (click (css "#leave"))
    (expect-text (css "#end") "0 hot, none: abc")
    (expect-law)
    (click (css "#back"))
    (expect-text (css "#end") "0 hot, parentNode: abc")
    (expect-law)
    (click (css "#leave"))
    (expect-text (css "#end") "0 hot, none: abc")
    (advance 700)
    (expect-text (css "#forms") "")
    (expect-text (css "#fixed") "")
    (expect-law)
    (click (css "#back"))
    (expect-text (css "#end") "0 hot, parentNode: abc")
    (advance 450)
    (expect-law)
    ; The effect `focus!` on a form.
    (click (css "#focus"))
    (expect-text (css "#sent") "focused")
    (expect-law)
    ; The data of a submit, whose field is `elements`.
    (click (css "#submit-elements"))
    (expect-text (css "#sent") "elements v")
    (expect-law)))
