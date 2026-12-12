; The steps of the DVUI spec driver (docs/BOINK_SPECS.md 6.2) on tests/dvui/apps/spec_controls.roc:
; fill, check, select-option, marks and the checks, with the label, role, text and css
; locators. Its app is of the dvui vocabulary only, so the html runners refuse it
; (spec_controls.blitz.verdict; spec-native and spec-web do not take tests/dvui/specs).
(test "Controls: fill, check, select and marks on DVUI"
  (setup (app "tests/dvui/apps/spec_controls.roc" dvui))
  (steps
    (expect-document-title "Controls: ")
    (fill (label "Name") "Ada")
    (expect-text (css "#greeting") "Hello Ada")
    (expect-document-title "Controls: Ada")
    (check (role checkbox :name "I agree"))
    (expect-checked (role checkbox :name "I agree") true)
    (expect-text (css "#agreed") "agreed true")
    (uncheck (role checkbox :name "I agree"))
    (expect-checked (role checkbox :name "I agree") false)
    (select-option (css "#size") "l")
    (expect-text (css "#size-shown") "size l")
    (mark-node (role button :name "Send") "send")
    (click (text "Send"))
    (expect-text (css "#sent") "sent Ada")
    (expect-same-node (role button :name "Send") "send")
    (expect-attr (css "#greeting") "id" "greeting")
    (expect-no-attr (css "#greeting") "class")
    (expect-disabled (role button :name "Send") false)
    (expect-count (css "label") 4)
    (expect-law)))
