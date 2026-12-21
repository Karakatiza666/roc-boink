; HT1 (M1, M6): a server `template` that matches the view is adopted, and so is its content (the
; HTML parser puts a template's children in its content, not in its child nodes): its text that
; differs (a page script changed it) gets the view's text with no repair, the template has no
; child node of its own, and the content is as a fresh mount builds it. Its content is static
; (HE1); the hole on the template element itself updates.
(test "hydration: a template and its content are adopted"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#tpl") "tpl")
    (only web (host page-script "templateText"))
    (only web (host release-boot))
    (expect-hydrated)
    (only web (host expect-repairs 0))
    (expect-same-node (css "#tpl") "tpl")
    (expect-count (css "#tpl > *") 0)
    (only web (host page-script "templateSame"))
    (expect-law)
    (expect-attr (css "#tpl") "data-n" "0")
    (click (css "#inc"))
    (expect-attr (css "#tpl") "data-n" "1")
    (only web (host page-script "templateSame"))
    (expect-law)))
