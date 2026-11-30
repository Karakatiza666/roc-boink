; The steps the web runner takes from tests/spec/Missing.roc (dblclick too), and press
; (tests/spec/spec_page.roc). The native and the web runner give the lines of
; steps.verdict (spec-native, spec-web).
(test "Steps: focus, select, submit, pointer, marks, press"
  (setup (app "tests/spec/spec_page.roc"))
  (steps
    (mark-node (role button :name "Add") "add")
    (focus (label "Name"))
    (expect-focused (label "Name"))
    (blur (label "Name"))
    (select-option (label "Size") "Large")
    (expect-text (test-id "size") "size l")
    (expect-value (label "Size") "l")
    (fill (label "Name") "Bo")
    (submit (label "Name"))
    (expect-text (test-id "sent") "sent Bo")
    (press (label "Name") "Backspace")
    (expect-value (label "Name") "B")
    (expect-text (test-id "greeting") "Hello B")
    (pointer-down (test-id "pad"))
    (expect-text (test-id "pad") "downs 1, ups 0")
    (pointer-up (test-id "pad"))
    (expect-text (test-id "pad") "downs 1, ups 1")
    (dblclick (test-id "twice"))
    (expect-text (test-id "twice") "clicks 2, double 1")
    (click (role button :name "Add"))
    (expect-same-node (role button :name "Add") "add")
    (expect-law)))
