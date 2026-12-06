; RX1 on the hosts with a stylesheet engine (tests/spec/raw_text): the web runner reads no text
; of a `style` or `script`, so this spec reads what each stylesheet does. `#css-a` (static text
; and a hole) and `#css-b` (two holes) hide their paragraphs, `#next` shows them; the law holds
; the script's text and every other node to the static render. Before, the mount threw on the
; web and on Blitz. A value that would end `#css-a` empties its whole text (its paragraph
; shows) and makes no element (XS1 (d)). raw_text.scm checks the texts on native and Blitz.
(test "raw text: a text hole beside other text children, by its stylesheet"
  (setup
    (app "tests/spec/raw_text/app.roc")
    (hosts web blitz))
  (steps
    (expect-absent (css "#t-a"))
    (expect-absent (css "#t-b"))
    (expect-text (css "#title") "T none")
    (expect-text (css "#area") "v=none")
    (expect-law)
    (click (css "#next"))
    (expect-visible (css "#t-a"))
    (expect-visible (css "#t-b"))
    (expect-text (css "#title") "T block")
    (expect-law)
    (click (css "#bad"))
    (expect-visible (css "#t-a"))
    (expect-count (css "#bad-b") 0)
    (expect-law)))
