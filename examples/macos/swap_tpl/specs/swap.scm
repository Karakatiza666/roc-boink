; MAA3 (docs/ANIMATION_DESIGN.md 4.7): the content swap. Six stacks with `transition:swap`:
; `Fade` (the default), `Push(Left)`, `MoveIn(Top)`, `Reveal(Bottom)`, `Push(Right)` with
; `|always`, and `Push(Top)`; and a seventh stack with no transition whose `{#if}` has no `{:else}`
; (`transition:swap` on it is a boink error: it has no branch to swap for).
; `expect-appkit transition<Type>` counts the CATransition each stack plays, by its type, and
; `transitionFrom<Edge>` the subtype it passes, on the Mac (Anim.swift) and in the Linux test
; host's model alike. `swapLayerFlipped` 0: the stacks' layers are y up (not geometry-flipped), so
; a swap from the top passes `.fromBottom` and one from the bottom `.fromTop` (two and one here).
; - Flip: each of the six swaps its branch (a removal and an insert in one batch); the seventh only
;   inserts, and has no swap.
; - Flip back: the same, the sixth only removes.
; - Under Reduce Motion (`motion reduce`): a push, a move-in or a reveal is a fade, unless `|always`.
(test "swap"
  (setup
    (app "examples/macos/swap_tpl/app.roc" macos))
  (steps
    (expect-visible (text "Fade master"))
    (click (role button :name "Flip"))
    (expect-visible (text "Fade detail"))
    (expect-visible (text "Shown"))
    (only macos (expect-appkit swapLayerFlipped 0 0))
    (only macos (expect-appkit transitionFromBottom 2 2))
    (only macos (expect-appkit transitionFromTop 1 1))
    (only macos (expect-appkit transitionFromLeft 1 1))
    (only macos (expect-appkit transitionFromRight 1 1))
    (only macos (expect-appkit transitionFade 1 1))
    (only macos (expect-appkit transitionPush 3 3))
    (only macos (expect-appkit transitionMoveIn 1 1))
    (only macos (expect-appkit transitionReveal 1 1))
    (click (role button :name "Flip"))
    (expect-visible (text "Reveal master"))
    (only macos (expect-appkit transitionFade 1 1))
    (only macos (expect-appkit transitionPush 3 3))
    (only macos (expect-appkit transitionMoveIn 1 1))
    (only macos (expect-appkit transitionReveal 1 1))
    (only macos (motion reduce))
    (click (role button :name "Flip"))
    (expect-visible (text "Push detail"))
    (only macos (expect-appkit transitionFade 5 5))
    (only macos (expect-appkit transitionPush 1 1))
    (only macos (expect-appkit transitionMoveIn 0 0))
    (only macos (expect-appkit transitionReveal 0 0))
    (only macos (expect-appkit transitionFromRight 1 1))
    (only macos (expect-appkit transitionFromBottom 0 0))
    (expect-law)))
