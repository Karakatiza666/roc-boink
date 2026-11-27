; The steps of the desktop spec driver (docs/BOINK_SPECS.md 6.2) on the test page
; (tests/spec/spec_page.roc): fields, the focus, keys, visibility and attributes. The
; native, web and desktop runners give the lines of fields.verdict (spec-native,
; spec-web, spec-desktop); DVUI refuses it (fields.dvui.verdict).
(test "Fields: fill, press, focus and the checks of a page"
  (setup (app "tests/spec/spec_page.roc"))
  (steps
    (expect-absent (text "Hello Ada"))
    (click (role button :name "Add"))
    (expect-text (label "clicks") "1")
    (fill (label "Name") "Ada")
    (expect-value (label "Name") "Ada")
    (expect-focused (label "Name"))
    (expect-text (test-id "greeting") "Hello Ada")
    (expect-visible (text "Hello Ada"))
    (press (label "Name") "Backspace")
    (expect-value (label "Name") "Ad")
    (fill (label "Name") "Bo")
    (expect-text (test-id "greeting") "Hello Bo")
    (focus (role button :name "Add"))
    (expect-focused (role button :name "Add"))
    (click (text "Add"))
    (expect-text (css "span[aria-label]") "2")
    (expect-count (css "p") 5)
    (expect-attr (css "input") "id" "who")
    (expect-no-attr (css "input") "disabled")
    (expect-disabled (role button :name "Add") false)
    (expect-law)))
