; The steps of the Blitz spec driver (docs/BOINK_SPECS.md 6.2) on the test page
; (tests/spec/spec_page.roc): fields, the focus, keys, visibility and attributes. The
; native, web and Blitz runners give the lines of fields.verdict (spec-native,
; spec-web, spec-blitz; `check` is a click, which the checkbox counts); DVUI refuses it.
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
    (expect-attr (css "#who") "id" "who")
    (expect-no-attr (css "#who") "disabled")
    (expect-disabled (role button :name "Add") false)
    (check (role checkbox :name "Agree"))
    (expect-checked (role checkbox :name "Agree") true)
    (expect-text (test-id "agree-clicks") "clicks 1")
    ; Row KE0: `Primary+` is Control on these runners off Apple; `:code` is the physical key
    ; (`z` on the AZERTY place of US `w`), with the key text as written (`S` with no Shift,
    ; as under Caps Lock; on the web a synthetic event, Primary as Control). Row KE1: a
    ; letter under Primary comes in lower case.
    (press (role button :name "Add") "Primary+k")
    (expect-text (test-id "keys") "k KeyK primary")
    (press (role button :name "Add") "z" :code "KeyW")
    (expect-text (test-id "keys") "z KeyW")
    (press (role button :name "Add") "Primary+S" :code "KeyS")
    (expect-text (test-id "keys") "s KeyS primary")
    (expect-law)))
