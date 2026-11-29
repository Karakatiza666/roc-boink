; Converted from tests/dvui/scripts/textsync.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Text entry sync, dispatch and innermost-wins through DVUI
; (tests/dvui/apps/textsync.roc; DESIGN.md 6.11, the round-2 prototype's 7 checks). Needs the
; DVUI driver (`zig build dvui-test-walk -Ddvui`): `write` and `click_at` exist only there. 1.
; A button click gives exactly one `click`; its hole writes the count.
(test "DVUI scripts/textsync"
  (setup
    (app "tests/dvui/apps/textsync.roc" dvui)
    (hosts dvui-walk))
  (steps
    (click (css "#inc"))
    (only dvui-walk (host expect dispatched "click button#inc"))
    (expect-text (css "#count") "count 1")
    (expect-calls 7)
    ; 2. Typing: one `input` with the whole text; the model upper-cases, the cell changes and
    ; the buffer follows by a splice (not echoed as input).
    (fill (css "#name") "hello")
    (only dvui-walk (host expect dispatched "input text_input#name hello"))
    (expect-text (css "#greet") "hello HELLO")
    (only dvui-walk (host expect edit "#name" "HELLO"))
    (expect-attr (css "#name") "value" "HELLO")
    (only dvui-walk (host expect splices 1))
    (expect-focused (css "#name"))
    ; 3. The caret survives model rewrites: two Lefts put it before "LO"; x and y land there.
    ; A caret that jumped to the end would give HELXLOY.
    (press "ArrowLeft")
    (press "ArrowLeft")
    (only dvui-walk
      (host expect dispatched)
      (host write "x")
      (host expect dispatched "input text_input#name HELxLO")
      (host expect edit "#name" "HELXLO")
      (host write "y")
      (host expect dispatched "input text_input#name HELXyLO")
      (host expect edit "#name" "HELXYLO"))
    (expect-text (css "#greet") "hello HELXYLO")
    ; 4. One splice per changed cell, no echo: three so far.
    (only dvui-walk
      (host expect splices 3)
      ; A cell that changes to what the buffer already holds splices nothing.
      (host write "1")
      (host expect dispatched "input text_input#name HELXY1LO")
      (host expect edit "#name" "HELXY1LO")
      (host expect splices 3))
    ; 5. Enter: `submit`; the model clears the draft, the buffer follows (splice 4).
    (press "Enter")
    (only dvui-walk (host expect dispatched "submit text_input#name"))
    (expect-text (css "#submitted") "HELXY1LO")
    (only dvui-walk
      (host expect edit "#name" "")
      (host expect splices 4)
      ; 6. The checkbox: DVUI toggles a copy; the model owns `checked`.
      (host toggle "#agree")
      (host expect dispatched "change checkbox#agree true"))
    (expect-checked (css "#agree") true)
    (only dvui-walk
      (host toggle "#agree")
      (host expect dispatched "change checkbox#agree false"))
    (expect-checked (css "#agree") false)
    ; 7. A button inside a clickable row: only the button fires; the row's own area fires the row.
    (click (css "#inner"))
    (only dvui-walk (host expect dispatched "click button#inner"))
    (expect-text (css "#clicks") "row 0 inner 1")
    (only dvui-walk
      (host click_at "#card" 6 -6)
      (host expect dispatched "click row#card"))
    (expect-text (css "#clicks") "row 1 inner 1")
    ; A disabled button: DVUI reports the click, the host drops it.
    (only dvui-walk
      (host click_at "#off" -4 -4)
      (host expect dispatched)
      (host expect disabled 1))
    (expect-text (css "#count") "count 1")
    (expect-law)))
