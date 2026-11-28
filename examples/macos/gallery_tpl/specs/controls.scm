; Upstream's controls.scm (roc-native-macos examples/gallery/tests/specs): a dropdown choice,
; and a shortcut the app hears twice. Upstream ends on an `expect-dump` of the laid-out
; window; here the checks are the controls' values and the app's own texts. The checkbox
; starts the indeterminate bar (value 1), and the segmented control swaps the page (`{#key}`).
; The screenshot of the page is for a person to look at (the Mac runner writes it; nothing
; compares it).
(test "Gallery: controls"
  (setup
    (app "examples/macos/gallery_tpl/app.roc" macos))
  (steps
    (expect-visible (text "Gallery"))
    (expect-visible (text "You picked Apple"))
    (expect-value (role combobox :name "") "Apple")
    (expect-value (role slider :name "" :nth 0) "40")
    (expect-attr (role progressbar :name "" :nth 0) "value" "40")
    (expect-attr (role progressbar :name "" :nth 0) "width" "fill-at-least:160")
    (expect-attr (role progressbar :name "" :nth 1) "width" "fill-at-least:160")
    (only macos (screenshot "gallery_tpl-controls.png"))
    (select-option (role combobox :name "") "Cherry")
    (expect-visible (text "You picked Cherry"))
    (expect-value (role combobox :name "") "Cherry")
    (expect-checked (label "Working") false)
    (expect-attr (role progressbar :name "" :nth 1) "value" "0")
    (check (label "Working"))
    (expect-checked (label "Working") true)
    (expect-attr (role progressbar :name "" :nth 1) "value" "1")
    (uncheck (label "Working"))
    (expect-attr (role progressbar :name "" :nth 1) "value" "0")
    (press "Meta+n")
    (press "Meta+n")
    (select-option (role radiogroup :name "") "Shortcuts")
    (expect-visible (text "2"))
    (expect-absent (text "CHOICE"))
    (expect-count (role slider :name "") 0)
    (select-option (role radiogroup :name "") "Controls")
    (expect-visible (text "You picked Cherry"))
    (expect-value (role combobox :name "") "Cherry")
    (expect-law)))
