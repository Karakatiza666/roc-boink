; Design 0010, MC-S17: an image file shows as a picture, `asset-image` with `src` set to the
; file's URL. A file that is not an image has no picture, and Clear removes it. The Mac runner
; reads no picture here (a spec file has no path), so the checks are of the attributes.
(test "File inspector: an image file shows as a picture"
  (setup
    (app "examples/macos/file_inspector/app.roc" macos)
    (file "my photo.png" "image/png" "png")
    (file "notes.md" "text/markdown" "# Notes\n"))
  (steps
    (files (role button :name "Choose Files…") "my photo.png" "notes.md")
    (expect-visible (text "2 files"))
    (expect-count (css "asset-image") 0)
    (click (role button :name "Inspect" :nth 0))
    (expect-attr (css "asset-image") "src" "file://<spec>/my photo.png")
    (expect-attr (css "asset-image") "scaling" "fit")
    (expect-attr (css "asset-image") "aria-label" "Preview of my photo.png")
    (click (role button :name "Inspect" :nth 1))
    (expect-visible (text "# Notes"))
    (expect-count (css "asset-image") 0)
    (click (role button :name "Inspect" :nth 0))
    (expect-count (css "asset-image") 1)
    (click (role button :name "Clear"))
    (expect-count (css "asset-image") 0)
    (expect-law)))
