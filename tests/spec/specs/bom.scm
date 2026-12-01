; A string that starts with U+FEFF keeps it (tests/spec/bom): the page is the static render. Web
; only: the strings of the page script.
(test "bom: U+FEFF at the start of a string is a character of it"
  (setup
    (app "tests/spec/bom/app.roc")
    (hosts web))
  (steps
    ; The name of an attribute: no `srcdoc`.
    (expect-count (css "iframe[srcdoc]") 0)
    (wait 100)
    (expect-document-title "Boink")
    ; The name of a style property, the first of its attribute: no `color`.
    (expect-css (css "#style") color "rgb(0, 0, 0)")
    (expect-law)
    (click (css "#on"))
    (expect-attr (css "#value") title "﻿on")
    (expect-value (css "#field") "﻿on")
    (expect-attr (css "#static") title "﻿on")
    ; The texts.
    (expect-law)))
