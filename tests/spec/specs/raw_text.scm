; RX1: a raw text element (`style`, `script`) with a text hole beside other text children is
; one text node, the children's texts in order (tests/spec/raw_text). Before, the mount threw
; on Blitz (and on the web, raw_text_web.scm): the anchor of the hole was part of the raw text.
; The RCDATA elements (`title`, `textarea`) keep their nodes. A value that would end the
; `style` empties its whole text and makes no element (XS1 (d)); before, the native runner kept
; it. The texts of each element: the web runner reads no text of a `style` or `script`.
(test "raw text: a text hole beside other text children"
  (setup
    (app "tests/spec/raw_text/app.roc")
    (hosts native blitz))
  (steps
    (expect-text (css "#css-a") "#t-a { display: none }")
    (expect-text (css "#css-b") "#t-b { display: none }")
    (expect-text (css "#js") "/* n=0 */")
    (expect-text (css "#title") "T none")
    (expect-text (css "#area") "v=none")
    (expect-law)
    (click (css "#next"))
    (expect-text (css "#css-a") "#t-a { display: block }")
    (expect-text (css "#css-b") "#t-b { display: block }")
    (expect-text (css "#js") "/* n=1 */")
    (expect-text (css "#title") "T block")
    (expect-law)
    (click (css "#bad"))
    (expect-text (css "#css-a") "")
    (expect-count (css "#bad-b") 0)
    (expect-law)))
