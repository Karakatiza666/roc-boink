; Converted from tests/desktop/queue/accent.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c).
(test "Desktop queue/accent"
  (setup
    (app "tests/desktop/queue/accent.roc")
    (hosts desktop))
  (steps
    (size 180 348)
    ; Desktop work queue Q4 (docs/gpu/blitz-design.md 12): checkboxes and radio buttons paint
    ; their accent with `accent-color` (CSS UI 4 7.1: "The UA should use the specified
    ; accent-color to draw whichever parts of the element's control(s) would have otherwise
    ; been styled with an accent color"). Stylo patch 0001 builds the property for Servo (the
    ; `expect css` lines), Blitz patch 0033 paints with it (the pixel golden). Rows, top to
    ; bottom: `auto` (black: Blitz keeps `color`), red on the inputs, green inherited from the
    ; row, `currentcolor` (the inputs' purple `color`), Tailwind's `accent-primary`
    ; (examples/desktop/tw.css, blue), disabled (Blitz's gray). Each row: a checked checkbox, a
    ; checked radio button, an unchecked checkbox (its border is the accent too, Blitz's
    ; choice). Q4a (CSS UI 4 7.1: "The UA must maintain contrast for legibility of the
    ; control"; Blitz patch 0034): the last two rows, a light accent (#ffeb3b: the tick and
    ; the radio button's gap are black, white's contrast with it is 1.2) and a dark one
    ; (#1a237e: they stay white). The rows above keep white (contrast 3 or more). The golden
    ; allows 1 pixel in 1000 to differ (the default 5 would hide the 214 that differ without
    ; 0034). Q4b (CSS UI 4 7.1: "If the color supplied is partially or fully transparent, the
    ; user agent must first pre-compose it over the Canvas system color and use the resulting
    ; (now opaque) color as the accent color"; Blitz patch 0038): the last row, red at 50% on a
    ; blue row whose inputs have a transparent background. Before 0038 the blue showed through
    ; the accent and the tick stayed white.
    (expect-css (css "#auto-box") accent-color "auto")
    (expect-css (css "#own-box") accent-color "rgb(220, 30, 30)")
    (expect-css (css "#inherited-dot") accent-color "rgb(0, 150, 60)")
    (expect-css (css "#tw-box") accent-color "rgb(40, 100, 220)")
    (expect-css (css "#light-box") accent-color "rgb(255, 235, 59)")
    (expect-css (css "#half-box") accent-color "rgba(220, 30, 30, 0.5)")
    (only desktop (host expect pixels "tests/desktop/queue/goldens/accent.png" 32 1))
    (expect-law)))
