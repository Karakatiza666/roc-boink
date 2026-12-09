; MAA3 (docs/ANIMATION_DESIGN.md 4.7): the content swap. Five stacks with `transition:swap`, one
; kind each: `Fade` (the default), `Push(Left)`, `MoveIn(Top)`, `Reveal(Bottom)`, and
; `Push(Right)` with `|always`; and a sixth with `transition:swap` whose `{#if}` has no `{:else}`.
; `expect-appkit transition<Type>` counts the CATransition each stack plays, by its type, on the
; Mac (Anim.swift) and in the Linux test host's model alike.
; - Flip: each of the five swaps its branch (a removal and an insert in one batch); the sixth only
;   inserts, which is no swap.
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
    (only macos (expect-appkit transitionFade 1 1))
    (only macos (expect-appkit transitionPush 2 2))
    (only macos (expect-appkit transitionMoveIn 1 1))
    (only macos (expect-appkit transitionReveal 1 1))
    (click (role button :name "Flip"))
    (expect-visible (text "Reveal master"))
    (only macos (expect-appkit transitionFade 1 1))
    (only macos (expect-appkit transitionPush 2 2))
    (only macos (expect-appkit transitionMoveIn 1 1))
    (only macos (expect-appkit transitionReveal 1 1))
    (only macos (motion reduce))
    (click (role button :name "Flip"))
    (expect-visible (text "Push detail"))
    (only macos (expect-appkit transitionFade 4 4))
    (only macos (expect-appkit transitionPush 1 1))
    (only macos (expect-appkit transitionMoveIn 0 0))
    (only macos (expect-appkit transitionReveal 0 0))
    (expect-law)))
