; The capture check does not take a number of the model for a pointer to a part of the model
; (tests/spec/number_address.roc). It did, and told of a holder that is not there.
(test "Capture check: a number with the value of an address is not a part of the model"
  (setup
    (app "tests/spec/number_address.roc")
    (hosts web))
  (steps
    (expect-text (css "#len") "8192")
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (click (css "#next"))
    (expect-text (css "#n") "16")
    (expect-law)))
