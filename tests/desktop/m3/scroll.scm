; Converted from tests/desktop/m3/scroll.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: scrolling on a real Blitz document
; (layout.roc): a wheel over the list scrolls it (and fires its `scroll` handler); it stops at
; the end (30 rows of 20 px in a 100 px box with a 1 px border: at most 500); the document
; scrolls when the wheel is over it and it overflows.
(test "Desktop m3/scroll"
  (setup
    (app "tests/desktop/m3/layout.roc")
    (hosts desktop))
  (steps
    (only desktop (host expect scroll "#scroller" 0 0))
    (wheel (css "#scroller") 60)
    (only desktop (host expect scroll "#scroller" 0 60))
    (expect-text (css "#status") "picked ; scrolled yes; resized 0; saves 0")
    (wheel (css "#scroller") 10000)
    (only desktop (host expect scroll "#scroller" 0 500))
    ; The list clips its rows: a point above it (in #wrap) hits #wrap, not a row scrolled
    ; out of view there (patch 0008).
    (expect-visible (css "#wrap"))
    (wheel (css "#scroller") -10000)
    (only desktop (host expect scroll "#scroller" 0 0))
    (size 480 300)
    (wheel (css "#wrap") 100)
    (expect-scroll 0 100)
    (expect-law)))
