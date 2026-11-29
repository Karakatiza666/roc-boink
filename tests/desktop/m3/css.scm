; Converted from tests/desktop/m3/css.txt by scripts/spec-from-txt.py desktop
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M3: styles on a real Blitz document (layout.roc),
; the DVUI css and styled intents (their .styles goldens) as computed values: `:hover`,
; `:checked + label`, `:focus`, a class that redefines custom properties, a child combinator
; in the raw text of the `<style>` element.
(test "Desktop m3/css"
  (setup
    (app "tests/desktop/m3/layout.roc")
    (hosts desktop))
  (steps
    (expect-css (css "#hover") background-color "rgb(250, 250, 200)")
    (pointer-move (css "#hover"))
    (expect-css (css "#hover") background-color "rgb(255, 200, 0)")
    (pointer-move (css "#wrap"))
    (expect-css (css "#hover") background-color "rgb(250, 250, 200)")
    (expect-css (css "#check-label") color "rgb(20, 20, 20)")
    (click (css "#check"))
    (expect-checked (css "#check") true)
    (expect-css (css "#check-label") color "rgb(0, 128, 0)")
    (expect-css (css "#check-label") font-weight "700")
    (click (css "#check-label"))
    (expect-checked (css "#check") false)
    (expect-css (css "#check-label") color "rgb(20, 20, 20)")
    (expect-css (css "#themed") color "rgb(20, 20, 20)")
    (click (css "#dark"))
    (expect-attr (css "#layout") "class" "dark")
    (expect-css (css "#themed") color "rgb(230, 230, 230)")
    (expect-css (css "#themed") background-color "rgb(30, 30, 35)")
    (only desktop (host focus "#name"))
    (expect-css (css "#name") outline-color "rgb(40, 100, 220)")
    (expect-css (css "#grid") display "grid")
    (expect-law)))
