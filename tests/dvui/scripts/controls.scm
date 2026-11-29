; Converted from tests/dvui/scripts/controls.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Batch 2A controls (tests/dvui/apps/controls.roc) through
; DVUI's testing backend. Regenerate the goldens after an intended change with
; BOINK_GOLDEN_WRITE=1, then review.
(test "DVUI scripts/controls"
  (setup
    (app "tests/dvui/apps/controls.roc" dvui)
    (hosts dvui-walk))
  (steps
    (only dvui-walk
      (host expect rects "tests/dvui/goldens/controls.rects")
      (host expect styles "tests/dvui/goldens/controls.styles"))
    ; Rich text: a link inside a label runs its handler.
    (click (css "text_link"))
    (expect-text (css "#log") "link")
    ; A radio group and a select picked from its open menu.
    (only dvui-walk (host pick "#radio" g))
    (expect-attr (css "#radio") "selected" "g")
    (only dvui-walk (host pick "#sel" z))
    (expect-attr (css "#sel") "selected" "z")
    (only dvui-walk
      (host expect dispatched "change select#sel z")
      ; The slider dragged from its knob to 42; the progress bar follows the model.
      (host slide "#level" 42))
    (expect-attr (css "#level") "value" "42")
    (expect-attr (css "#bar") "fraction" "0.42")
    ; Focus events: typing focuses the entry (focus in), Tab moves on (focus out, hb focus).
    (fill (css "#name") "abc")
    (expect-text (css "#log") "focus in")
    (press "Tab")
    (expect-text (css "#log") "hb focus")
    (expect-focused (css "#hb"))
    ; Shortcuts: exact modifiers; they fire while an entry has the focus unless it takes the key.
    (press "Control+s")
    (expect-text (css "#counts") "saved 1 keys 0 hovered no")
    (fill (css "#name") "abcd")
    (press "Control+s")
    (expect-text (css "#counts") "saved 2 keys 0 hovered no")
    ; ctrl+a is the entry's (select all): no key subscription runs.
    (press "Control+a")
    (expect-text (css "#counts") "saved 2 keys 0 hovered no")
    (press "F5")
    (expect-text (css "#log") "f5")
    ; A key no widget takes and no shortcut matches goes to on_key_down.
    (press "Tab")
    (press "x")
    (expect-text (css "#log") "key x")
    (expect-text (css "#counts") "saved 2 keys 1 hovered no")
    ; Hover events of a button.
    (pointer-move (css "#hb"))
    (expect-text (css "#counts") "saved 2 keys 1 hovered yes")
    (pointer-move (css "#log"))
    (expect-text (css "#counts") "saved 2 keys 1 hovered no")
    ; The IME guard: preedit text is not sent; the commit is one input.
    (fill (css "#name") "")
    (only dvui-walk
      (host compose "ka")
      (host expect edit "#name" "ka"))
    (expect-attr (css "#name") "value" "")
    (only dvui-walk
      (host expect dispatched)
      (host write "か")
      (host expect edit "#name" "か"))
    (expect-attr (css "#name") "value" "か")
    (only dvui-walk (host expect dispatched "input text_input#name か"))
    (expect-law)
    ; Embedded assets: an image whose asset the app did not add is one check line.
    (only dvui-walk (host checks "<image> src: no asset \"nowhere\" (add it with Desktop.add_assets! in init!)"))
    (fill (css "#name") "missing")
    (expect-count (css "image") 2)
    (expect-law)))
