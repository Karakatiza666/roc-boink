; The stripes of a lazy list (WN3): the host keeps the child number that each row has in the list
; with no spacers, modulo `stripe`, so `:nth-child(odd)` and `:nth-child(3n)` colour the same rows
; after any scroll. tests/spec/lazy/app.roc: `#box` has the rule on `:nth-child(odd)` (the default
; stripe 2); `#six` has `stripe: 6` and the rule on `:nth-child(3n)`. A row at place p is child p + 1
; of its list: green when p is even in `#box`, red when p + 1 is a multiple of 3 in `#six`.
(test "lazy: the stripes after scrolls of 1, 2 and 7 rows"
  (setup
    (app "tests/spec/lazy/app.roc")
    (hosts web blitz))
  (steps
    (expect-css (css "#box #r0") background-color "rgb(0, 128, 0)")
    (expect-css (css "#box #r1") background-color "rgba(0, 0, 0, 0)")
    (expect-css (css "#six #r2") background-color "rgb(255, 0, 0)")
    (scroll (css "#box") 1 7)
    (expect-css (css "#box #r2") background-color "rgb(0, 128, 0)")
    (expect-css (css "#box #r1") background-color "rgba(0, 0, 0, 0)")
    (scroll (css "#six") 1 7)
    (expect-css (css "#six #r2") background-color "rgb(255, 0, 0)")
    (expect-css (css "#six #r3") background-color "rgba(0, 0, 0, 0)")
    (scroll (css "#box") 3 7)
    (expect-css (css "#box #r4") background-color "rgb(0, 128, 0)")
    (expect-css (css "#box #r3") background-color "rgba(0, 0, 0, 0)")
    (scroll (css "#six") 3 7)
    (expect-css (css "#six #r5") background-color "rgb(255, 0, 0)")
    (expect-css (css "#six #r4") background-color "rgba(0, 0, 0, 0)")
    (scroll (css "#box") 10 7)
    (expect-css (css "#box #r10") background-color "rgb(0, 128, 0)")
    (expect-css (css "#box #r11") background-color "rgba(0, 0, 0, 0)")
    (scroll (css "#six") 10 7)
    (expect-css (css "#six #r11") background-color "rgb(255, 0, 0)")
    (expect-css (css "#six #r10") background-color "rgba(0, 0, 0, 0)")
    (expect-law)))
