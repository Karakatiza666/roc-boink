; Core Print (design 0010 3.6): the print panel, a closed panel, the PDF of an element, and a
; PDF of an element that is not there.
(test "Invoice: print and PDF"
  (setup
    (app "examples/macos/invoice/app.roc" macos))
  (steps
    (click (role button :name "Print"))
    (expect-visible (text "printed"))
    (expect-host "print page")
    (host-answer "print" "" :status 7)
    (click (role button :name "Print"))
    (expect-visible (text "dismissed"))
    (expect-host "print page")
    (click (role button :name "Make PDF"))
    (expect-visible (text "PDF of 15 bytes"))
    (expect-host "print pdf invoice")
    (host-answer "print-pdf" "no element with this id" :status 4)
    (click (role button :name "Make PDF"))
    (expect-visible (text "failed: no element with this id"))
    (expect-host "print pdf invoice")
    (expect-law)))
