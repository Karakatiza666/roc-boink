; The debug check of the check host on examples/promises_l3/app.roc (was tests/e2e/promises_test.roc,
; split here into one spec for each kind of promise: keys, items, shape, scope, capture). Each
; button of the app breaks one promise the types do not enforce (docs 6.7), and the check names
; it in one line: `expect-promise` takes the one new line since the last one, and an
; `expect-law` after it finds no line it did not take. Web only: the debug check is the check
; host's. Here: duplicate keys of an each. The render law holds; a root handler that fixes the
; list tells nothing. The checkpoint (`expect-react`, BOINK_SPECS 17) reads past the claimed line,
; as `expect-law` does.
(test "promises: duplicate keys of an each"
  (setup
    (app "examples/promises_l3/app.roc")
    (hosts web))
  (steps
    (expect-law)
    (click (css "#dup"))
    (expect-promise "broken promise: each keys: key \"k0\" is at items 0 and 2. The keys of an each must be unique among its items")
    (click (css "#reset"))
    (expect-law)
    (expect-react "reset" :skip starts cancels ends running)))
