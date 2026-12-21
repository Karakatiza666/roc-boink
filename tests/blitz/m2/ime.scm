; Converted from tests/blitz/m2/ime.txt by scripts/spec-from-txt.py blitz
; (docs/BOINK_SPECS.md 6.9, SP4c). Milestone M2: IME through Blitz, headless
; (examples/blitz/todos_l3/todos.roc). winit's `Ime` events become Blitz `UiEvent::Ime` 1:1
; (window.rs); here they are synthesised. Blitz edits the focused input's editor: preedit text
; is not the value (no `input`), a commit is. Blitz asks the shell to enable IME and to place
; the candidate window when a text input has the focus (`ShellProvider::set_ime_enabled`,
; `set_ime_cursor_area`); the window forwards both to winit (`Window::request_ime_update`).
(test "Blitz m2/ime"
  (setup
    (app "examples/blitz/todos_l3/todos.roc")
    (hosts blitz))
  (steps
    (size 480 640)
    (only blitz (host expect ime off))
    (click (css "#new"))
    (expect-focused (css "#new"))
    (only blitz
      (host expect ime on)
      (host expect ime-area)
      (host type "#new" "mil")
      (ime enable)
      (ime preedit "にほん" 9))
    (expect-value (css "#new") "mil")
    (only blitz
      (ime preedit "日本" 6)
      (ime commit "日本"))
    (expect-value (css "#new") "mil日本")
    (expect-attr (css "#new") "value" "mil日本")
    (only blitz
      (ime preedit "ご" 3)
      (ime preedit "" 0)
      (ime commit ""))
    (expect-value (css "#new") "mil日本")
    (press "Backspace")
    (expect-value (css "#new") "mil日")
    (press "Enter")
    (expect-text (css "#list > div span") "mil日")
    (expect-value (css "#new") "")
    (expect-document-title "Todos (1)")
    (click (css "#theme"))
    (only blitz
      (host expect ime off)
      (ime disable))
    (expect-law)))
