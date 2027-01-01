; `<boink:media feature="prefers-color-scheme">`: the system appearance. The handler is told
; once when the subscription starts (light: a run does not depend on the Mac's setting), then
; on each change of the app's appearance; `scheme` is the host step that changes it, and a
; change to the same appearance reports nothing. BOINK_APPEARANCE=dark starts the run dark.
(test "Appearance: light at mount, dark, light again"
  (setup
    (app "examples/macos/appearance/app.roc" macos))
  (steps
    (expect-subs 5)
    (expect-visible (text "appearance: light"))
    (expect-visible (text "1 reports"))
    (only macos (scheme dark))
    (expect-visible (text "appearance: dark"))
    (expect-visible (text "2 reports"))
    (only macos (screenshot "appearance-dark.png"))
    (only macos (scheme dark))
    (expect-visible (text "2 reports"))
    (only macos (scheme light))
    (expect-visible (text "appearance: light"))
    (expect-visible (text "3 reports"))
    ; MV-SV20: the accessibility settings, each told at mount with its default keyword, then on
    ; its own host event with the keyword of the setting on or off.
    (expect-visible (text "motion: no-preference"))
    (expect-visible (text "contrast: no-preference"))
    (expect-visible (text "transparency: no-preference"))
    (expect-visible (text "inverted: none"))
    (host-event "media" "prefers-reduced-motion reduce")
    (expect-visible (text "motion: reduce"))
    (host-event "media" "prefers-contrast more")
    (expect-visible (text "contrast: more"))
    (host-event "media" "prefers-reduced-transparency reduce")
    (expect-visible (text "transparency: reduce"))
    (host-event "media" "inverted-colors inverted")
    (expect-visible (text "inverted: inverted"))
    (host-event "media" "prefers-contrast no-preference")
    (expect-visible (text "contrast: no-preference"))
    (host-event "media" "prefers-reduced-motion no-preference")
    (expect-visible (text "motion: no-preference"))
    (expect-law)))

