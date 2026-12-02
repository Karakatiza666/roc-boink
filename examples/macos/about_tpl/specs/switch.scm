; Upstream's switch.scm (roc-native-macos examples/about/tests/specs): the picture switches
; between its vector and bitmap assets. Upstream ends each step on an `expect-dump` of the
; laid-out window (the images' pixel sizes, the frame sizes); the runner here dumps the tree
; on stderr (`dump`, structure only) and checks the chosen asset, the segmented control and
; the texts by attribute. The image is the first `asset-image`; the second is the caption's
; mark. On the Mac, the screenshot of each state is for a person to look at (nothing
; compares it); the assets are the files of examples/macos/about_tpl/assets (ROC_ASSETS).
(test "switch"
  (setup
    (app "examples/macos/about_tpl/app.roc" macos))
  (steps
    (expect-count (css "asset-image") 2)
    (expect-attr (css "asset-image" :nth 0) "asset" "icon.png")
    (expect-attr (css "asset-image" :nth 0) "scaling" "fit")
    (expect-attr (css "asset-image" :nth 0) "aria-label" "The chosen image")
    (expect-attr (css "asset-image" :nth 1) "asset" "mark.pdf")
    (expect-attr (css "text" :nth 0) "text-style" "title1")
    (expect-attr (css "text" :nth 0) "weight" "semibold")
    (expect-visible (text "Version 1.0"))
    (expect-attr (text "Version 1.0") "color" "secondary-label")
    (expect-attr (text "Images from assets/, beside src/") "color" "tertiary-label")
    (expect-value (css "segmented") "Bitmap")
    (only macos (screenshot "about_tpl-bitmap.png"))
    (select-option (css "segmented") "Vector")
    (expect-value (css "segmented") "Vector")
    (expect-attr (css "asset-image" :nth 0) "asset" "mark.pdf")
    (expect-attr (css "asset-image" :nth 1) "asset" "mark.pdf")
    (only macos (screenshot "about_tpl-vector.png"))
    (select-option (css "segmented") "Bitmap")
    (expect-attr (css "asset-image" :nth 0) "asset" "icon.png")
    (only macos (dump))))
