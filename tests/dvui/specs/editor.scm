; The keys of `<code_editor>` (platforms/dvui/host/editor.zig) on tests/spec/editor/dvui.
; `#text` shows a tab, a line feed and a carriage return as `\t`, `\n` and `\r`, and `#place`
; the selection in bytes.
(test "DVUI code editor: keys, selection, indent, line ends, one letter in a large text"
  (setup
    (app "tests/spec/editor/dvui/app.roc" dvui)
    (hosts dvui-walk))
  (steps
    ; Tab goes to the next multiple of 4, Enter keeps the indent.
    (press (css "#src") "a")
    (press "Tab")
    (press "b")
    (expect-text (css "#text") "a   b")
    (expect-text (css "#place") "5")
    (press "Home")
    (press "Tab")
    (press "End")
    (press "Enter")
    (press "c")
    (expect-text (css "#text") "    a   b\\n    c")
    (expect-focused (css "#src"))
    ; Tab with lines selected moves each of them, Shift+Tab moves them back.
    (press "Control+a")
    ; DVUI puts the caret of Control+a at the start.
    (expect-text (css "#place") "15 to 0")
    (press "Tab")
    (expect-text (css "#text") "        a   b\\n        c")
    (press "Shift+Tab")
    (press "Shift+Tab")
    (press "Shift+Tab")
    (expect-text (css "#text") "a   b\\nc")
    (expect-text (css "#place") "7 to 0")
    ; One undo for each of the three, then the steps of the typing.
    (click (css "#undo"))
    (expect-text (css "#text") "    a   b\\n    c")
    ; The app's text: a tab, a CRLF line end, characters of 4 and 2 bytes.
    (click (css "#small"))
    (expect-text (css "#text") "if x\\n\\t1 TODO\\r\\nend 😀é")
    (press (css "#src") "Control+Home")
    (press "ArrowDown")
    (press "End")
    (expect-text (css "#place") "12")
    (press "y")
    (expect-text (css "#text") "if x\\n\\t1 TODOy\\r\\nend 😀é")
    ; Right goes over the whole line end, Left goes back over it.
    (press "ArrowRight")
    (expect-text (css "#place") "15")
    (press "ArrowLeft")
    (expect-text (css "#place") "13")
    (press "Control+End")
    (expect-text (css "#place") "25")
    (press "Backspace")
    (press "Backspace")
    (expect-text (css "#text") "if x\\n\\t1 TODOy\\r\\nend ")
    ; Enter after a line that ends with CRLF gives CRLF.
    (press "Enter")
    (expect-text (css "#text") "if x\\n\\t1 TODOy\\r\\nend \\r\\n")
    ; Escape, then Tab, leaves the editor.
    (press "Escape")
    (press "Tab")
    (expect-focused (css "#undo"))
    ; One letter in the middle of 51,000 and of 510,000 bytes: the edit crosses, not the text.
    (click (css "#big"))
    (press (css "#src") "Control+Home")
    (press "ArrowDown")
    (only dvui-walk (host bench_key "y" 50))
    (only dvui-walk (host expect key_us 16000))
    (only dvui-walk (host expect key_sent 32))
    (expect-text (css "#size") "51050 bytes")
    (click (css "#huge"))
    (press (css "#src") "Control+Home")
    (press "ArrowDown")
    (only dvui-walk (host bench_key "y" 20))
    (only dvui-walk (host expect key_sent 32))
    (expect-text (css "#size") "510020 bytes")
    (expect-law)))
