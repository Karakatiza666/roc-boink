; IM2 (docs/BOINK_CONSOLIDATE.md): on Blitz a composition ends as Chromium ends it on blur. When
; the focus leaves a field with a preedit, by Tab, by a click on another field, by a focus from
; code or by a blur, the preedit is committed into the field's value as an input method commits
; it (its `input`, then one `change` at the blur), no preedit stays in the field, and the field
; that takes the focus is empty. The first focus is a click: a first focus from code gives Blitz
; no value to compare a later `change` with (a separate finding of IM2).
(test "IM2 a composition committed on blur"
  (setup
    (app "tests/blitz/compose/blur/app.roc")
    (hosts blitz))
  (steps
    (click (css "#a"))
    (only blitz (ime preedit "日" 1))
    (press "Tab")
    (expect-focused (css "#b"))
    (expect-value (css "#a") "日")
    (expect-text (css "#m") "日||1")
    (only blitz (host expect composing "#a" false))
    (expect-value (css "#b") "")
    (focus (css "#a"))
    (only blitz (ime preedit "本" 1))
    (click (css "#b"))
    (expect-focused (css "#b"))
    (expect-value (css "#a") "日本")
    (expect-text (css "#m") "日本||2")
    (only blitz (host expect composing "#a" false))
    (expect-value (css "#b") "")
    (focus (css "#a"))
    (only blitz (ime preedit "語" 1))
    (focus (css "#b"))
    (expect-value (css "#a") "日本語")
    (expect-text (css "#m") "日本語||3")
    (only blitz (host expect composing "#a" false))
    (focus (css "#a"))
    (only blitz (ime preedit "は" 1))
    (blur (css "#a"))
    (expect-value (css "#a") "日本語は")
    (expect-text (css "#m") "日本語は||4")
    (only blitz (host expect composing "#a" false))
    (expect-value (css "#b") "")
    (expect-law)))
