; XS1 (h): the render law's parse of the static render is inert. The host line `static` makes the
; static render an `img` with a broken source and a handler (`window.__ran = 1`), then a `tr` at the
; top, which the HTML parser drops. Neither parse (the HTML parser's in `checkNesting`, the
; reader's in `build`) runs the handler: they are in an inert document. The nesting line is the
; same as the live document's parse gave: the context of the parse is `root`'s element.
; `window.__ran` stays unset (`expect static undefined`).
(test "XS1h static render: the law's parse runs no handler"
  (setup
    (app "tests/spec/template_reader/app.roc")
    (hosts web))
  (steps
    (expect-law)
    (only web
      (host static "<img src=\"data:image/png;base64,AA==\" onerror=\"window.__ran = 1\"><tr><td>a</td></tr>")
      (click (css "#inc"))
      (advance 50)
      (expect-promise "broken promise: html nesting: at div, the view has <tr>, the HTML parser gives text \"a\". A server render of this view does not hydrate as it is: use valid HTML nesting")
      (expect-law-fail "render <img onerror=\"window.__ran = 1\" src=\"data:image/png;base64,AA==\"></img><tr><td>a</td></tr>, live DOM <div><button id=\"inc\">inc</button><template id=\"t\"><p title=\"x\">in 1</p><b>b1</b></template><p id=\"after\">1</p></div>")
      (host expect static "undefined"))))
