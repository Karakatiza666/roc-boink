; A deep link of the routed example on the Blitz host (`--route=`): the docs page in French at
; once, under the root layout, with its title. A link to the guarded page while signed out is
; replaced with the login; Alt+Left goes back to the docs, Alt+Right forward to the login. (The
; deep link opens a page with no request: the host's staged routes come with the first step, after
; the mount.) The web's deep links are routes_deep_link.scm and routes_guard_link.scm.
(test "routes on Blitz: a deep link, Alt+Left and Alt+Right"
  (setup
    (app "examples/routes_tpl/app.roc")
    (initial-location "/routes_tpl/fr/docs")
    (hosts blitz))
  (steps
    (expect-text (css "#docs-lang") "Docs in fr")
    (expect-document-title "Docs")
    (expect-current-location "/routes_tpl/fr/docs")
    (click (css "#to-new"))
    (expect-current-location "/routes_tpl/login")
    (expect-absent (css "#new-post"))
    (press "Alt+ArrowLeft")
    (expect-current-location "/routes_tpl/fr/docs")
    (expect-text (css "#docs-lang") "Docs in fr")
    (press "Alt+ArrowRight")
    (expect-current-location "/routes_tpl/login")
    (expect-law)))
