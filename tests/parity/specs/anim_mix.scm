; tests/parity/anim/anim_mix.txt as a spec (docs/BOINK_SPECS.md 6.5, SP4a), on the web and
; Blitz runners with the same lines. Desktop work queue Q8a (Stylo patch 0004): an animation
; changes a property that also has a `transition`. CSS Transitions 1 3: "transitions do not
; start when the computed value of a property changes as a result of declarative animation (as
; opposed to scripted animation)". #m1 (plain CSS: `transition: opacity 300ms` and `@keyframes
; fadein`, 1 s, no fill) and #m2 (Tailwind `transition` and `animate-bounce`) get their
; animation from #mix. Before 0004 a new animation's first value started a transition on both
; (two `transitionrun`, "mix run" in the log), and when #m1's animation ended a 300 ms
; transition ran from its last value (0.5 here) back to 1. Q8d (Stylo patch 0007): #m3::before
; has `transition: opacity 300ms` and gets the same fade from #mix. Before 0007 the
; stale-value half of 0004 covered elements only: when the fade ended, a transition of the
; pseudo-element ran from 0.5 back to 1 (a "mix run" in the log, an animation on #m3 after the
; fade).
(test "Parity anim_mix"
  (setup
    (app "tests/parity/anim/anim_web.roc")
    (bare)
    (hosts web blitz))
  (steps
    (size 200 300)
    (advance 0)
    (expect-text (css "#log") "a1 start")
    (click (css "#mix"))
    (advance 0)
    (expect-animations (css "#m1") 1)
    (expect-animations (css "#m2") 1)
    ; 0 without `subtree`: the animation is the pseudo-element's (Web Animations 1 6.8; Q8e).
    (expect-animations (css "#m3") 0)
    (expect-animations (css "#m3") 1 subtree)
    (expect-css (css "#m1") opacity "0")
    (advance 150)
    (expect-css (css "#m1") opacity "0.15")
    (advance 350)
    (expect-css (css "#m1") opacity "0.5")
    (expect-text (css "#log") "a1 start")
    ; The animation ends (no fill): opacity 1 at once, and no transition.
    (advance 510)
    (expect-css (css "#m1") opacity "1")
    (expect-animations (css "#m1") 0)
    (expect-animations (css "#m3") 0)
    (expect-text (css "#log") "a1 start, a1 end")
    ; Removing an animation (Tailwind's bounce, infinite) starts no transition either, and its
    ; value goes (Stylo patch 0005; CSS Animations 1 3: an animation does not affect the
    ; computed value "after it is removed"). Before 0005 #m2 kept its last transform.
    (click (css "#mix"))
    (advance 100)
    (expect-animations (css "#m2") 0)
    (expect-css (css "#m2") transform "none")
    (expect-text (css "#log") "a1 start, a1 end")
    (expect-animating false)
    ; The event data of an animation, and of a pseudo-element's animation (Q8g): every event,
    ; each element's in its order. `#by-element`, not `#all`: Chromium sends the events of one
    ; frame in the order of its elements' heap addresses (Blink's kPointerOrder), so the order
    ; across elements in `#all` changed with the specs that ran before on the page.
    (expect-entry (css "#all") "m3 animationstart fadein ::before")
    (expect-text (css "#by-element") "a1 animationstart fadein, a1 animationend fadein, m1 animationstart fadein, m1 animationend fadein, m2 animationstart bounce, m2 animationiteration bounce, m2 animationcancel bounce, m3 animationstart fadein ::before, m3 animationend fadein ::before")
    (expect-law)))
