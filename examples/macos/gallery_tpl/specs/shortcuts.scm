; Command-N counts a press and Command-K resets it (C4: the `shortcut` elements of the
; gallery). `press "Meta+n"` is the spec package's chord for Command-N (`Control`, `Alt`,
; `Shift` and `Meta` are Control, Option, Shift and Command); the hosts turn it into the word
; of the schema (`cmd+n`, docs/BOINK_SCHEMA.md 21.2). The Mac runner makes an NSEvent and sends
; it through the window's key path, so the shortcut is taken before AppKit sees it. A chord no
; `shortcut` lists (`Shift+Meta+n`) is not heard. `Primary+k` is Command-K on the macOS
; runner (row KE0). The shortcuts belong to the window, so they
; count on every page. The screenshot of the page is for a person to look at.
(test "Gallery: shortcuts"
  (setup
    (app "examples/macos/gallery_tpl/app.roc" macos))
  (steps
    (press "Meta+n")
    (select-option (role radiogroup :name "") "Shortcuts")
    (expect-visible (text "1"))
    (press "Meta+n")
    (press "Meta+n")
    (expect-visible (text "3"))
    (press "Shift+Meta+n")
    (press "n")
    (expect-visible (text "3"))
    (press "Meta+k")
    (expect-visible (text "0"))
    (press "Meta+n")
    (expect-visible (text "1"))
    (press "Primary+k")
    (expect-visible (text "0"))
    (expect-count (css "shortcut") 2)
    (expect-attr (css "shortcut" :nth 0) "keys" "cmd+n")
    (expect-attr (css "shortcut" :nth 1) "keys" "cmd+k")
    (only macos (screenshot "gallery_tpl-shortcuts.png"))
    (expect-law)))
