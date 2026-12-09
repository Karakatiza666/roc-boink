; MAA2 (docs/ANIMATION_DESIGN.md 4.7): the table row kinds. Five lists, one row kind each:
; `row_fade`; `row_slide` with its defaults (Down in, Up out); `row_slide` Left in, Right out;
; `row_gap` in and `row_fade` out; `row_slide|always` Up in, Down out. `expect-appkit insert<Effect>`
; and `remove<Effect>` count the table's animated inserts and removals by effect, on the Mac
; (Lists.swift) and in the Linux test host's table model alike.
; - Add: one insert per list, each with its own effect; nothing is removed.
; - Drop: one removal per list.
; - Under Reduce Motion (`motion reduce`): a slide or a gap is a fade, unless `|always`.
(test "row-effects"
  (setup
    (app "examples/macos/row_effects_tpl/app.roc" macos))
  (steps
    (expect-visible (text "3 rows"))
    (click (role button :name "Add"))
    (expect-visible (text "4 rows"))
    (only macos (expect-appkit insertRows 5 5))
    (only macos (expect-appkit insertAnimated 5 5))
    (only macos (expect-appkit insertFade 1 1))
    (only macos (expect-appkit insertSlideDown 1 1))
    (only macos (expect-appkit insertSlideLeft 1 1))
    (only macos (expect-appkit insertGap 1 1))
    (only macos (expect-appkit insertSlideUp 1 1))
    (only macos (expect-appkit removeAnimated 0 0))
    (click (role button :name "Drop"))
    (expect-visible (text "3 rows"))
    (only macos (expect-appkit removeRows 5 5))
    (only macos (expect-appkit removeAnimated 5 5))
    (only macos (expect-appkit removeFade 2 2))
    (only macos (expect-appkit removeSlideUp 1 1))
    (only macos (expect-appkit removeSlideRight 1 1))
    (only macos (expect-appkit removeSlideDown 1 1))
    (only macos (expect-appkit insertAnimated 0 0))
    (only macos (motion reduce))
    (click (role button :name "Add"))
    (expect-visible (text "4 rows"))
    (only macos (expect-appkit insertAnimated 5 5))
    (only macos (expect-appkit insertFade 4 4))
    (only macos (expect-appkit insertSlideUp 1 1))
    (only macos (expect-appkit insertSlideDown 0 0))
    (only macos (expect-appkit insertSlideLeft 0 0))
    (only macos (expect-appkit insertGap 0 0))
    (click (role button :name "Drop"))
    (expect-visible (text "3 rows"))
    (only macos (expect-appkit removeAnimated 5 5))
    (only macos (expect-appkit removeFade 4 4))
    (only macos (expect-appkit removeSlideDown 1 1))
    (only macos (expect-appkit removeSlideUp 0 0))
    (only macos (expect-appkit removeSlideRight 0 0))
    (expect-law)))
