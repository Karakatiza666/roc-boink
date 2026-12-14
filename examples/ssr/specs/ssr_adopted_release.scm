; The release flavor of the SSR example (DP2; scripts/e2e-deploy.sh runs a NAME_release spec
; on that flavor only): its page has no test hook and its boot.js no `check: true`, so the page keeps
; no server nodes; expect-adopted reads only app.hydration, which the release runtime has.
(test "ssr release: adopted with no test hook"
  (setup
    (page "/items/3?name=Ada")
    (hosts web))
  (steps
    (expect-body-lacks "/_boink/boot.js" "serverNodes")
    (expect-body-lacks "/_boink/boot.js" "check: true")
    (expect-body-lacks "/" "check-hook")
    (expect-adopted)
    (click (css "#inc"))
    (expect-text (css "#count") "1")
    (expect-count (css "#items li") 3)))
