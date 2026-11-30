; `<boink:media feature="prefers-color-scheme">`: the system appearance. The handler is told
; once when the subscription starts (light: a run does not depend on the Mac's setting), then
; on each change of the app's appearance; `scheme` is the host step that changes it, and a
; change to the same appearance reports nothing. BOINK_APPEARANCE=dark starts the run dark.
(test "Appearance: light at mount, dark, light again"
  (setup
    (app "examples/macos/appearance_tpl/app.roc" macos))
  (steps
    (expect-subs 1)
    (expect-visible (text "appearance: light"))
    (expect-visible (text "1 reports"))
    (only macos (scheme dark))
    (expect-visible (text "appearance: dark"))
    (expect-visible (text "2 reports"))
    (only macos (screenshot "appearance_tpl-dark.png"))
    (only macos (scheme dark))
    (expect-visible (text "2 reports"))
    (only macos (scheme light))
    (expect-visible (text "appearance: light"))
    (expect-visible (text "3 reports"))
    (expect-law)))
