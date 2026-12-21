; HY1 (A1): an attribute the view gives, static (class) or a hole (title), has the view's value
; after hydration; the element is adopted, not rebuilt.
(test "hydration: an adopted element gets the view's attributes"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#hello") "hello")
    (only web (host page-script "attrView"))
    (only web (host release-boot))
    (expect-same-node (css "#hello") "hello")
    (expect-attr (css "#hello") "class" "card")
    (expect-attr (css "#hello") "title" "Ada")
    (only web (host expect-repairs 0))
    (expect-law)))
