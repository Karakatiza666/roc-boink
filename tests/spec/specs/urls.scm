; A `javascript:` URL is no attribute of the page (docs/RECIPES.md, "XSS"): tests/spec/urls.
; Each `expect-law` compares the page (runtime.js) with the static render (`View.refuses`) on
; every row of hostlib/test/urls.txt. A URL that runs writes the title. Web only: the native
; hosts load no page.
(test "urls: a javascript: URL from the model is refused"
  (setup
    (app "tests/spec/urls/app.roc")
    (hosts web))
  (steps
    ; Good URLs: in the holes of every row, and on the links. A static one is refused at once.
    (expect-law)
    (expect-attr (css "#hole") href "#good")
    (expect-attr (css "#prop") href "#good")
    (expect-attr (css "#formaction") formaction "#good")
    (expect-no-attr (css "#static") href)
    (expect-count (css "#table .refuse b[href='/good']") 25)
    ; The same nodes with a refused URL: the good one goes.
    (click (css "#bad"))
    (expect-law)
    (expect-count (css "#table .refuse [href], #table .refuse [src], #table .refuse [action], #table .refuse [formaction], #table .refuse [xlink\\:href], #table .refuse [data]") 0)
    (expect-count (css "#table .keep > *") 114)
    (expect-count (css "#table .keep > [href], #table .keep > [src], #table .keep > [title], #table .keep > [value], #table .keep > [cite], #table .keep > [poster], #table .keep > [hrefs], #table .keep > [data-href], #table .keep > [xhref], #table .keep > [link\\:href]") 114)
    (expect-count (css "#links [href], #links [xlink\\:href], #links [action], #links [formaction]") 0)
    ; Follow each link: nothing runs.
    (click (css "#hole"))
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#prop"))
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#static"))
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#derive"))
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#svg text"))
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#xlink text"))
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#form"))
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#formaction"))
    (wait 100)
    (expect-document-title "Boink")
    (click (css "#navigate"))
    (wait 100)
    (expect-document-title "Boink")
    ; What runs with no click.
    (click (css "#frames"))
    (expect-visible (css "#framed"))
    (wait 100)
    (expect-count (css "#framed [src], #framed [data]") 0)
    (expect-document-title "Boink")
    (expect-law)
    ; Good again.
    (click (css "#bad"))
    (expect-attr (css "#hole") href "#good")
    (expect-count (css "#framed [src], #framed [data]") 3)
    (expect-law)))
