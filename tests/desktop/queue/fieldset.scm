; Converted from tests/desktop/queue/fieldset.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/fieldset"
  (setup
    (app "tests/desktop/queue/fieldset.roc")
    (hosts desktop))
  (steps
    (size 400 300)
    ; Desktop work queue Q2d (docs/gpu/blitz-design.md 12): a disabled `fieldset` disables the
    ; controls inside it, except those in its first `legend` (HTML; Blitz patch 0023). The same
    ; markup behaves this way in Chromium and Firefox.
    ;
    ; Disabled: no click (nor to the fieldset around), no focus, `:disabled` matches; the
    ; legend's button is enabled and its click bubbles to the fieldset.
    (expect-css (css "#in-btn") color "rgb(160, 160, 160)")
    (expect-css (css "#in-text") color "rgb(160, 160, 160)")
    (expect-css (css "#legend-btn") color "rgb(0, 90, 0)")
    (expect-css (css "#fs") background-color "rgb(240, 240, 240)")
    (only desktop (host pointer "#in-btn" "0.5" "0.5"))
    (expect-text (css "#log") "")
    (only desktop (host pointer "#in-text" "0.5" "0.5"))
    (only desktop (host expect nofocus))
    (expect-text (css "#log") "")
    (click (css "#legend-btn"))
    (expect-focused (css "#legend-btn"))
    (expect-text (css "#log") "legend|fs")
    ; Tab skips the disabled controls.
    (press "Tab")
    (expect-focused (css "#after"))
    (press "Shift+Tab")
    (expect-focused (css "#legend-btn"))
    ; A button inserted while the fieldset is disabled is disabled.
    (click (css "#add"))
    (expect-count (css "#extra") 1)
    (expect-css (css "#extra") color "rgb(160, 160, 160)")
    (only desktop (host pointer "#extra" "0.5" "0.5"))
    (expect-text (css "#log") "legend|fs")
    ; The fieldset enabled: its controls get clicks, the focus and `:enabled`.
    (click (css "#toggle"))
    (expect-css (css "#in-btn") color "rgb(0, 90, 0)")
    (expect-css (css "#extra") color "rgb(0, 90, 0)")
    (expect-css (css "#fs") background-color "rgba(0, 0, 0, 0)")
    (click (css "#in-btn"))
    (expect-focused (css "#in-btn"))
    (expect-text (css "#log") "legend|fs|in|fs")
    (press "Tab")
    (expect-focused (css "#in-text"))
    ; Disabled again.
    (click (css "#toggle"))
    (expect-css (css "#in-btn") color "rgb(160, 160, 160)")
    (only desktop (host pointer "#in-btn" "0.5" "0.5"))
    (expect-text (css "#log") "legend|fs|in|fs")
    (expect-law)))
