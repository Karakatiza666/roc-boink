; examples/promises_l3/app.roc (keys.scm says more): a shape handler (on_click_shape) that changes an
; item that stays in the list. The render law breaks too, and a root handler that fixes the list
; tells nothing.
(test "promises: a shape handler that changes a kept item"
  (setup
    (app "examples/promises_l3/app.roc")
    (hosts web))
  (steps
    (click (css "#shape"))
    (expect-promise "broken promise: shape handler: the \"click\" handler (.keeps_items(), on_shape or on_click_shape) changed the item \"k1\" that stays in an each: a hole changed from \"k1\" to \"k1 changed\"")
    (expect-law-fail "render k1 changed, live DOM k1")
    (click (css "#reset"))
    (expect-law)))
