; tests/parity/anim/anim_starting.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web
; and desktop runners with the same lines. Desktop work queue Q8, step A2: CSS Transitions 2
; `@starting-style` (Stylo patch 0003, Blitz 0036). A new element with a starting style fades
; in from it; before, it showed at opacity 1 at once. #s1 is plain CSS, #s2 Tailwind v4's
; `starting:opacity-0`.
(test "Parity anim_starting"
  (setup
    (app "tests/parity/anim/anim_web.roc")
    (bare)
    (hosts web desktop))
  (steps
    (size 200 300)
    (click (css "#show"))
    (expect-css (css "#s1") opacity "0")
    (expect-css (css "#s2") opacity "0")
    (advance 500)
    (expect-css (css "#s1") opacity "0.5")
    (expect-css (css "#s2") opacity "0.5")
    (advance 600)
    (expect-css (css "#s1") opacity "1")
    (expect-css (css "#s2") opacity "1")
    ; Shown again: a new element again, so the fade plays again.
    (click (css "#show"))
    (click (css "#show"))
    (advance 250)
    (expect-css (css "#s1") opacity "0.25")
    ; Q8b (Stylo patch 0006): the `::before` of #s3 has its own @starting-style; a transition
    ; of its opacity runs (on the pseudo-element, so #s3's own count includes it), and its
    ; `transitionrun` reaches #s3's handler, at each show. Before 0006 there was none.
    ; 0 without `subtree` (Web Animations 1 6.8: the target is the element, not its
    ; pseudo-element; Q8e).
    (expect-animations (css "#s3") 0)
    (expect-animations (css "#s3") 1 subtree)
    (expect-text (css "#log") "a1 start, s3 run, a1 end, s3 run")
    (advance 1000)
    (expect-animations (css "#s3") 0)
    ; The event data of a pseudo-element's transition (Q8g). Chromium puts a pseudo-element's
    ; events of one frame before the other elements' (docs/ANIMATION_DESIGN.md 8.2.3; the
    ; desktop follows the spec's order, Q8f), so these check entries, not the whole log.
    (expect-entry (css "#all") "s3 transitionrun opacity ::before")
    (expect-entry (css "#all") "s3 transitionend opacity ::before")
    (expect-entry (css "#all") "s1 transitionend opacity")
    (expect-entry (css "#all") "a1 animationend fadein")
    (expect-law)))
