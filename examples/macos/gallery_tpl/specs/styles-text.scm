; Upstream's styles-text.scm: the styles page draws its looks (each look is an attribute of
; the element, in the schema's grammar), and a text area keeps a line break. The screenshots
; of the Styles and Text pages are for a person to look at.
(test "Gallery: styles and text"
  (setup
    (app "examples/macos/gallery_tpl/app.roc" macos))
  (steps
    (select-option (role radiogroup :name "") "Styles")
    (expect-absent (text "CHOICE"))
    (expect-attr (text "Large Title") "text-style" "large-title")
    (expect-attr (text "Title 1") "text-style" "title1")
    (expect-attr (text "Headline") "text-style" "headline")
    (expect-no-attr (text "Body, the default") "text-style")
    (expect-attr (text "Caption, in the secondary label colour") "color" "secondary-label")
    (expect-attr (text "Monospaced 0123456789") "design" "monospaced")
    (expect-count (css "hover") 10)
    (expect-attr (css "box" :nth 2) "fill" "red")
    (expect-attr (css "box" :nth 11) "fill" "adaptive:24404b:9fc3cf")
    (expect-visible (text "Point at a colour to name it"))
    (only macos (screenshot "gallery_tpl-styles.png"))
    (select-option (role radiogroup :name "") "Text")
    (expect-absent (text "Large Title"))
    (expect-visible (text "1 lines, 0 bytes"))
    (fill (role textbox :name "") "Hello\nworld")
    (expect-value (role textbox :name "") "Hello\nworld")
    (expect-visible (text "2 lines, 11 bytes"))
    (only macos (screenshot "gallery_tpl-text.png"))
    (select-option (role radiogroup :name "") "Styles")
    (select-option (role radiogroup :name "") "Text")
    (expect-value (role textbox :name "") "Hello\nworld")
    (expect-law)))
