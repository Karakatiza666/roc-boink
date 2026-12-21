; LW1 (docs/BOINK_CONSOLIDATE.md): the web runner writes nothing into the page. `focus` and
; `expect-focused` on a role locator run a script on the element through Playwright's
; engines (`Missing.on!`, the protocol call evalOnSelectorAll). The runner's marks guard
; (tests/spec/web.roc `marks_js`) answers a runner mark in the DOM (an attribute
; `data-spec-...` under #app) with an app update at once, a click on "+", as an update that
; came between two round trips of a runner that numbered the elements: the render law then
; sees the marks, `expect-law` fails, and the count is 1. With no mark, nothing is clicked.
(test "LW1 marks: the runner writes nothing into the page"
  (setup
    (app "examples/counter_l3/app.roc")
    (hosts web))
  (steps
    (focus (role button :name "-"))
    (expect-focused (role button :name "-"))
    (expect-law)
    (expect-text (css "div") "+0-")))
