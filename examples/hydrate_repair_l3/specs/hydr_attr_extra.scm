; HY1 (A2): attributes the view does not give that run script or change behavior or identity
; go from an adopted element: a server `disabled`, an inline `onclick`, an `id` where the view has
; no static id, an `aria-*`. The click then runs the app's handler only.
(test "hydration: the sweep removes what the view does not give"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (mark-node (css "#inc") "inc")
    (only web (host page-script "attrExtra"))
    (only web (host release-boot))
    (expect-same-node (css "#inc") "inc")
    (expect-no-attr (css "#inc") "disabled")
    (expect-no-attr (css "#inc") "onclick")
    (expect-no-attr (css "#rows li" :nth 0) "id")
    (expect-no-attr (css "#rows li" :nth 0) "aria-hidden")
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (expect-document-title "Boink hydration repairs")
    (expect-law)))
