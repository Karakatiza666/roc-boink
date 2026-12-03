; A model write of `value=""` to a file input empties its list of selected files (HTML 4.10.5.4,
; the value IDL attribute in the "filename" mode: "On setting, if the new value is the empty
; string, empty the list of selected files"). The input's value is "C:\fakepath\" and the first
; file's name, or the empty string with no file; on Blitz the input then shows "No file chosen".
(test "A model write of an empty value empties the files of a file input"
  (setup
    (app "tests/parity/fileclear/app.roc")
    (hosts web blitz)
    (file "hello.txt" "text/plain" "hello"))
  (steps
    (expect-value (css "#pick") "")
    (files (css "#pick") "hello.txt")
    (expect-text (css "#name") "hello.txt")
    (expect-value (css "#pick") "C:\\fakepath\\hello.txt")
    (click (css "#clear"))
    (expect-value (css "#pick") "")
    (expect-text (css "#name") "hello.txt")
    (expect-law)))
