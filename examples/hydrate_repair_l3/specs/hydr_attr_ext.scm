; HY1 (A3): other attributes the view does not give stay: an extension's class, style and
; data-* on an adopted element.
(test "hydration: an extension's attributes stay"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host page-script "attrExt"))
    (only web (host release-boot))
    (expect-attr (css "#rows li" :nth 0) "class" "ext")
    (expect-attr (css "#rows li" :nth 0) "style" "outline: 1px solid red")
    (expect-attr (css "#rows li" :nth 0) "data-ext" "1")
    (only web (host expect-repairs 0))))
