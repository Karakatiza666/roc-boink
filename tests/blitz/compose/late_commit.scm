; IM2b (docs/BOINK_CONSOLIDATE.md): on Windows, IMM/TSF can send a composition's result as a
; commit after the focus moved, when the field's IME is disabled on blur; it reaches the field
; focused by then. IM2 already committed that text into the old field at the blur, so the host
; drops exactly one commit of the same text at another field before any other key or IME event.
; The Windows event order is replayed here: a preedit in #a, Tab, then the late commit.
; A bare commit with no preedit before it (dictation, some Linux IMEs) still inserts, and a late
; commit of a different text is not the blur's: it inserts in the focused field.
(test "IM2b a late commit after the blur"
  (setup
    (app "tests/blitz/compose/blur/app.roc")
    (hosts blitz))
  (steps
    (focus (css "#a"))
    (only blitz (ime preedit "日" 1))
    (press "Tab")
    (expect-focused (css "#b"))
    (only blitz (ime commit "日"))
    (expect-value (css "#b") "")
    (expect-value (css "#a") "日")
    (expect-text (css "#m") "日||1")
    (only blitz (ime commit "x"))
    (expect-value (css "#b") "x")
    (expect-text (css "#m") "日|x|1")
    (focus (css "#a"))
    (only blitz (ime preedit "本" 1))
    (press "Tab")
    (expect-focused (css "#b"))
    (only blitz (ime commit "語"))
    (expect-value (css "#a") "日本")
    (expect-value (css "#b") "x語")
    (expect-text (css "#m") "日本|x語|3")
    (expect-law)))
