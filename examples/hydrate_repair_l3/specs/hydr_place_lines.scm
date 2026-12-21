; D14 (RV12): a repair line ends in ` in {@render} at <place>` when the repair has a place, and has
; no such end when it has none or is the root rebuilt (kind 4). The page script calls the check
; hook (check-repairs.js) with a place as the runtime gives it; the real page then hydrates clean.
(test "hydration: the repair line names the {@render} place"
  (setup
    (page "/hydrate_repair_l3/?hold")
    (hosts web))
  (steps
    (only web (host page-script "placeLines"))
    (only web (host expect-log "boink: hydration repaired created div at #app>0 in {@render} at Page.boink:14:21"))
    (only web (host expect-log "boink: hydration repaired removed div at #app>0"))
    (only web (host expect-log "boink: hydration repaired rebuilt div at #app>0 in {@render} at Page.boink:3:5"))
    (only web (host expect-log "boink: hydration repaired rebuilt div at #app"))
    (only web (host release-boot))
    (only web (host expect-repairs 4))
    (expect-law)))
