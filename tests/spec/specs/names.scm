; The names of elements and attributes (docs/RECIPES.md, "XSS"): tests/spec/names. Each
; `expect-law` compares the page (the engine, runtime.js) with the static render (`View.render`)
; on every row of hostlib/test/names.txt. Markup that runs writes the title.
(test "names: a name that is none makes no markup"
  (setup
    (app "tests/spec/names/app.roc")
    (hosts web))
  (steps
    (expect-law)
    (expect-count (css "#table > .tag.keep") 19)
    (expect-count (css "#table > .tag.refuse") 80)
    (expect-count (css "#table > .attr.keep") 34)
    (expect-count (css "#table > .attr.refuse") 68)
    ; A refused tag: one element, with its attributes and children.
    (expect-count (css "#table > .refuse > boink-refused[a='1'][b='0'][c='1']:first-child + i:last-child") 80)
    (expect-count (css "#table > .keep > boink-refused") 0)
    (expect-count (css "#table > .tag > [a='1'][b='0'][c='1']:first-child + i:last-child") 99)
    ; A refused attribute name: no attribute. `*` has no name with `c` alone.
    (expect-count (css "#table > .attr.refuse > b[c='1']") 272)
    (expect-count (css "#table > .attr > b:nth-child(4)[c='1'] + svg:last-child > g[c='1']") 102)
    (expect-count (css "#table > .attr [srcdoc], #table > .attr [y], #table > .attr [onclick], #table > .attr img") 0)
    ; The handler and the holes of an element with a refused tag.
    (click (css "#kept"))
    (expect-text (css "#n") "1")
    (expect-text (css "#kept") "kept 1child")
    (expect-attr (css "#kept") title "1")
    (expect-count (css "boink-refused#kept > b") 1)
    (expect-count (css "#table > .refuse > boink-refused[b='1']") 80)
    (expect-law)
    ; Names that the model gives.
    (click (css "#bad"))
    (expect-count (css "#named > *") 8)
    (expect-count (css "#named > boink-refused") 3)
    (expect-count (css "#named img, #named [style], #named [srcdoc], #named [onload]") 0)
    (wait 100)
    (expect-document-title "Boink")
    (expect-law)))
