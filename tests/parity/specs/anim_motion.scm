; tests/parity/anim/anim_motion.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; desktop runners with the same lines. Desktop work queue Q8, step A1: Media Queries 5
; `prefers-reduced-motion` (Stylo patch 0002, stylo_atoms 0001, Blitz 0035). Before, both
; `reduce` and `no-preference` were false (#rm stayed black, and neither Tailwind variant
; applied).
(test "Parity anim_motion"
  (setup
    (app "tests/parity/anim/anim_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (expect-css (css "#rm") color "rgb(0, 128, 0)")
    (expect-css (css "#tw-motion") color "oklch(0.527 0.154 150.069)")
    (motion reduce)
    (expect-css (css "#rm") color "rgb(255, 0, 0)")
    (expect-css (css "#tw-motion") color "oklch(0.505 0.213 27.518)")
    (motion no-preference)
    (expect-css (css "#rm") color "rgb(0, 128, 0)")
    ; Every event of the wrappers, with its event data (the property or animation name; Q8g).
    (expect-text (css "#all") "a1 animationstart fadein")
    (expect-law)))
