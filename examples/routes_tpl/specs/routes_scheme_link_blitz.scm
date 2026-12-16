; A deep link of the app's URL scheme on the Blitz host (RT13, `boink build --url-scheme=myapp`): the
; system starts the app with `--route=myapp://routes_tpl/fr/docs`, which the host maps to
; /routes_tpl/fr/docs (the authority is the first segment), so the app opens on the docs page in
; French as it does for the path (routes_deep_link_blitz.scm). A link with a user in the authority is
; dropped, and the app starts at `/` (the host's unit tests; this spec is the mapped one).
(test "routes on Blitz: a link of the URL scheme opens the page"
  (setup
    (app "examples/routes_tpl/app.roc")
    (initial-location "myapp://routes_tpl/fr/docs")
    (hosts blitz))
  (steps
    (expect-text (css "#docs-lang") "Docs in fr")
    (expect-document-title "Docs")
    (expect-current-location "/routes_tpl/fr/docs")
    (expect-law)))
