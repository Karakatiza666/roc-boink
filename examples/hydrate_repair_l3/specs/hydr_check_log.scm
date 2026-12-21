; A failing spec, kept for its golden (hydr_check_log.verdict): the extra row's line names its
; place, so a line with another place is not there. It kills a runner whose `expect-log` ignores
; its text (scripts/spec-web.sh, JF3).
(test "hydration: expect-log fails on a line the page did not print"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host page-script "extraRow"))
    (only web (host release-boot))
    (only web (host expect-log "boink: hydration repaired removed li at #app>0>16>9"))))
