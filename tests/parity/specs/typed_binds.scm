; FM10 (docs/BOINK_SCHEMA.md 28): typed binds on the web and Blitz runners with one golden
; (tests/parity/typed_tpl). A number field on `Bind.Entry(I64)`: typed digits give the number,
; and text that is no number gives `Bad` (the web runtime's bad-input marker; Blitz gives the
; text), not `Empty`. A range on `U8`. A select of tag-union options: each option's DOM value is
; its place, so the choice by label gives the option's Roc value, also after the `{#each}` part
; moves. A checkbox's `onchange` with no bind gets a `Bool`.
(test "FM10 typed binds"
  (setup
    (app "tests/parity/typed_tpl/app.roc")
    (hosts web blitz))
  (steps
    (expect-value (css "#qty") "3")
    (focus (css "#qty"))
    (press "Control+a")
    (only web blitz (host type "#qty" "-"))
    (expect-text (css "#qtym") "bad")
    (press "Control+a")
    (only web blitz (host type "#qty" "12"))
    (expect-text (css "#qtym") "12")
    (press "Control+a")
    (press "Backspace")
    (expect-text (css "#qtym") "empty")
    (press (css "#level") "ArrowRight")
    (expect-text (css "#levelm") "6")
    (select-option (css "#plan") "Big team")
    (expect-text (css "#planm") "Team(50)")
    (click (css "#rotate"))
    (expect-text (css "#planm") "Team(50)")
    (select-option (css "#plan") "Small team")
    (expect-text (css "#planm") "Team(5)")
    (select-option (css "#plan") "Free")
    (expect-text (css "#planm") "Free")
    (click (css "#on"))
    (expect-text (css "#onm") "True")
    (expect-law)))
