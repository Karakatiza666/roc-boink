; MAA4a (docs/ANIMATION_DESIGN.md 4.7): the stack disclosure. `Details` (`in:disclose`,
; `out:disclose` of 300 ms) in a vertical stack, above `Footer`; `Badge` (`transition:disclose|always`)
; in a horizontal stack, before `Right`. `expect-appkit discloseShow` and `discloseHide` count the
; animated shows and hides, and `discloseNeighbours` those whose layout in the animation group
; moved a neighbour: on the Mac (Anim.swift, the frames of the stack's other arranged views) and in
; the Linux test host's model (a later child of the stack) alike.
; - Toggle: both show, each moving its neighbour.
; - Toggle: both hide; each node stays, its block leaving, until its hide ends (250 and 300 ms).
; - A show 100 ms into the hide revives the blocks: they show again from where they are.
; - Under Reduce Motion (`motion reduce`): `Details` goes and comes at once, no hide or show;
;   `Badge`, with `|always`, still plays.
(test "disclose"
  (setup
    (app "examples/macos/disclose_tpl/app.roc" macos))
  (steps
    (expect-absent (text "Details"))
    (click (role button :name "Toggle"))
    (expect-visible (text "Details"))
    (expect-visible (text "Badge"))
    (only macos
      (expect-appkit discloseShow 2 2)
      (expect-appkit discloseHide 0 0)
      (expect-appkit discloseNeighbours 2 2)
      (advance 250))
    (click (role button :name "Toggle"))
    (only macos
      (expect-appkit discloseHide 2 2)
      (expect-appkit discloseShow 0 0)
      (expect-appkit discloseNeighbours 2 2)
      (expect-leaving 2)
      (advance 250)
      (expect-leaving 1)
      (advance 50)
      (expect-leaving 0))
    (expect-absent (text "Details"))
    (click (role button :name "Toggle"))
    (only macos (advance 250))
    (click (role button :name "Toggle"))
    (only macos
      (expect-leaving 2)
      (advance 100))
    (click (role button :name "Toggle"))
    (only macos
      (expect-leaving 0)
      (expect-appkit discloseShow 2 2)
      (expect-appkit discloseNeighbours 2 2))
    (expect-count (text "Details") 1)
    (only macos
      (advance 250)
      (motion reduce))
    (click (role button :name "Toggle"))
    (only macos
      (expect-appkit discloseHide 1 1)
      (expect-appkit discloseNeighbours 1 1)
      (expect-leaving 1))
    (expect-absent (text "Details"))
    (only macos
      (advance 250)
      (expect-leaving 0))
    (click (role button :name "Toggle"))
    (expect-visible (text "Details"))
    (only macos
      (expect-appkit discloseShow 1 1)
      (expect-appkit discloseHide 0 0))
    (expect-law)))
