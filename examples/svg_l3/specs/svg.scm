; SVG and MathML parts on examples/svg_l3/ (was tests/e2e/svg_l3_test.roc; svg_nohydrate.scm runs
; the same steps on a mount from the templates). A part whose top node is in an `svg` or
; `math` element of its parent template must get that namespace, or the browser does not
; draw it; children of a `foreignObject` are HTML again. What the browser makes of the
; namespaces: each drawn SVG element is visible (a box that is not empty), a gradient stop
; gets its stop-color attribute as style, MathML gets its display and an `mi` its
; text-transform, and a `b` in an `mtext` is bold. Then attribute case (pathLength), holes
; and events on SVG elements, a switch of shapes (the rect's `width` is a property hole, an
; attribute of an SVG element), a rect in a label scope, shows of the path and the gradient,
; and the HTML input and span in the foreignObject. Here the page hydrates: the runtime
; adopts the server SVG first. tests/e2e/svg_l3_test.roc keeps the namespaceURI and localName
; checks of every element, which no step reads.
(test "svg: the hydrated page's SVG and MathML parts"
  (setup
    (page "/svg_l3/")
    (hosts web))
  (steps
    (expect-hydrated)
    (expect-count (css "#chart circle.pt") 3)
    (expect-count (css "#chart g.label text") 3)
    (expect-count (css "#eq mi") 3)
    (expect-visible (css "#chart circle.pt" :nth 0))
    (expect-visible (css "#chart circle.pt" :nth 1))
    (expect-visible (css "#chart circle.pt" :nth 2))
    (expect-visible (css "#chart g.label text" :nth 0))
    (expect-visible (css "#chart g.label text" :nth 1))
    (expect-visible (css "#chart g.label text" :nth 2))
    (expect-visible (css "#path"))
    (expect-visible (css "#shape"))
    (expect-visible (css "#keyed"))
    (expect-visible (css "#name"))
    (expect-css (css "#fade stop") stop-color "rgb(0, 0, 255)")
    (expect-css (css "#eq") display "math")
    (expect-css (css "#eq mi" :nth 0) text-transform "math-auto")
    (expect-css (css "#eq mtext b") font-weight "700")
    (expect-visible (css "#fo-input"))
    (expect-attr (css "#path") pathLength "100")
    (expect-attr (css "#chart circle.pt" :nth 0) r "5")
    (expect-attr (css "#chart circle.pt" :nth 0) class "pt")
    (expect-css (css "#chart circle.pt" :nth 0) fill "rgb(70, 130, 180)")
    (expect-attr (css "#chart circle.pt" :nth 1) r "5")
    (expect-attr (css "#chart circle.pt" :nth 1) class "pt")
    (expect-css (css "#chart circle.pt" :nth 1) fill "rgb(70, 130, 180)")
    (expect-attr (css "#chart circle.pt" :nth 2) r "5")
    (expect-attr (css "#chart circle.pt" :nth 2) class "pt")
    (expect-css (css "#chart circle.pt" :nth 2) fill "rgb(70, 130, 180)")
    ; Click handler, class, attribute and style holes of an item on an SVG element.
    (click (css "#chart circle.pt" :nth 1))
    (expect-attr (css "#chart circle.pt" :nth 0) r "5")
    (expect-attr (css "#chart circle.pt" :nth 1) r "7")
    (expect-attr (css "#chart circle.pt" :nth 1) class "pt big")
    (expect-css (css "#chart circle.pt" :nth 1) fill "rgb(255, 0, 0)")
    (expect-attr (css "#chart circle.pt" :nth 2) r "5")
    ; A switch of shapes; the rect has a property hole.
    (expect-count (css "circle#shape") 1)
    (expect-attr (css "#shape") r "10")
    (click (css "#shape"))
    (expect-count (css "rect#shape") 1)
    (expect-attr (css "#shape") width "20")
    (expect-visible (css "#shape"))
    (click (css "#shape"))
    (expect-count (css "ellipse#shape") 1)
    (expect-attr (css "#shape") rx "15")
    (expect-visible (css "#shape"))
    (click (css "#shape"))
    (expect-count (css "circle#shape") 1)
    (expect-visible (css "#shape"))
    ; A rect in a label scope with a focus.
    (click (css "#keyed"))
    (expect-attr (css "#keyed") width "15")
    ; A new item, then the show of the path and of the gradient off and on.
    (click (css "#add"))
    (expect-count (css "#chart circle.pt") 4)
    (expect-count (css "#eq mi") 4)
    (expect-visible (css "#chart circle.pt" :nth 3))
    (expect-attr (css "#path") d "M20 30 L60 50 L100 70 L140 30")
    (click (css "#line"))
    (click (css "#grad"))
    (expect-count (css "#path") 0)
    (expect-count (css "#fade") 0)
    (click (css "#line"))
    (click (css "#grad"))
    (expect-visible (css "#path"))
    (expect-attr (css "#path") pathLength "100")
    (expect-css (css "#fade stop") stop-color "rgb(0, 0, 255)")
    ; HTML in a foreignObject: an input event writes the SVG text; a show of a span.
    (fill (css "#fo-input") "Bob")
    (expect-text (css "#name") "Bob")
    (expect-text (css "#fo-span") "Bob")
    (fill (css "#fo-input") "")
    (expect-count (css "#fo-span") 0)
    (fill (css "#fo-input") "Cy")
    (expect-text (css "#fo-span") "Cy")
    (expect-visible (css "#fo-span"))
    (expect-law)))
