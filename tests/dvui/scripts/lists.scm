; Converted from tests/dvui/scripts/lists.txt by scripts/spec-from-txt.py dvui
; (docs/BOINK_SPECS.md 6.8, SP4b). Keyed moves, a filter, a switch, removes, task nodes and a
; timer subscription (tests/dvui/apps/lists.roc) through the engine (phase 7). The law is
; checked after every event.
(test "DVUI scripts/lists"
  (setup
    (app "tests/dvui/apps/lists.roc" dvui)
    (hosts dvui dvui-walk))
  (steps
    (only dvui dvui-walk
      (host expect texts "row.item label" "c" "a" "e" "b" "d")
      (host expect task_log "+row " "+row " "+row " "+row " "+row " "+ "))
    (expect-tasks "row " "row " "row " "row " "row " " ")
    (only dvui dvui-walk (host mark "row.item"))
    ; Keyed moves: each is a splice of the item's node range; no item mounts again.
    (click (css "#sort"))
    ; Labels (C4b): `.writes("items")` wakes the title and the keys, not the query, mode or ticks (7 before).
    (expect-calls 2)
    (only dvui dvui-walk
      (host expect texts "row.item label" "a" "b" "c" "d" "e")
      (host expect kept "row.item"))
    (click (css "#reverse"))
    (only dvui dvui-walk
      (host expect texts "row.item label" "e" "d" "c" "b" "a")
      (host expect kept "row.item"))
    (click (css "#rotate"))
    (only dvui dvui-walk (host expect texts "row.item label" "d" "c" "b" "a" "e"))
    (click (css "#front"))
    (click (css "#front"))
    (only dvui dvui-walk
      (host expect texts "row.item label" "a" "e" "d" "c" "b")
      (host expect kept "row.item")
      (host expect task_log)
      ; A filter: items leave the list (their task nodes are freed) and come back (mounted again).
      (host toggle "row.item checkbox" @1)
      (host toggle "row.item checkbox" @3))
    (click (css "#active"))
    (only dvui dvui-walk (host expect texts "row.item label" "a" "d" "b"))
    (expect-text (css "#mode") "showing active")
    (expect-attr (css "window") "title" "3 of 5")
    (only dvui dvui-walk (host expect task_log "-row " "-row "))
    (click (css "#done"))
    (only dvui dvui-walk
      (host expect texts "row.item label" "e" "c")
      (host expect task_log "-row " "-row " "-row " "+row " "+row "))
    (expect-text (css "#mode") "showing done")
    (click (css "#all"))
    (only dvui dvui-walk (host expect texts "row.item label" "a" "e" "d" "c" "b"))
    (expect-checked (css "row.item checkbox" :nth 1) true)
    (click (css "#sort"))
    (only dvui dvui-walk
      (host expect texts "row.item label" "a" "b" "c" "d" "e")
      (host expect task_log "+row " "+row " "+row "))
    ; A remove through the filtered lens.
    (click (css "row.item button.remove" :nth 2))
    (only dvui dvui-walk (host expect texts "row.item label" "a" "b" "d" "e"))
    (expect-attr (css "window") "title" "4 of 4")
    (only dvui dvui-walk (host expect task_log "-row "))
    ; effect: a new key frees the old task node and mounts a new one (one template, "name key" " ").
    (fill (css "#query") "ro")
    ; The query's scope (`/query`): its value hole and the effect key (7 before the labels).
    (expect-calls 2)
    (only dvui dvui-walk (host expect task_log "- " "+ "))
    (fill (css "#query") "roc")
    (only dvui dvui-walk (host expect task_log "- " "+ "))
    (fill (css "#query") "roc")
    (only dvui dvui-walk (host expect task_log))
    ; show: the sync task node mounts and goes with its part.
    (click (css "#sync"))
    ; `.writes("/sync")`, a path from the root: only the show flag.
    (expect-calls 1)
    (expect-tasks "row " "row " "row " "row " " " "sync ")
    (only dvui dvui-walk (host expect task_log "+sync "))
    (click (css "#sync"))
    (only dvui dvui-walk
      (host expect task_log "-sync ")
      ; A task node's starter (what the scheduler calls on mount) starts its task.
      (host expect started 0)
      (host fire task task "" @0)
      (host expect started 1)
      (host expect task_log))
    ; The old `expect count task 5` counted the task nodes, which are no elements of a
    ; locator; expect-tasks lists the same five.
    (expect-tasks "row " "row " "row " "row " " ")
    (only dvui dvui-walk
      (host fire task task "" @4)
      (host expect started 2)
      ; The timer subscription.
      (host fire every every "1")
      (host fire every every "2"))
    (expect-text (css "#ticks") "2")
    (expect-blocks 7)
    (expect-law)
    ; F1 (docs/gpu/improve-A-model.md 4.1): the task starter of the last visible item of a
    ; filtered list (`Lens.filtered`), with a hidden item after it. `Dvui.each` reads the
    ; item and writes it back in its place (batch 3A, follow-up 6), so the hidden item keeps
    ; its place (the swap-drop-append-swap take/put of `Lift.each` through the old positional
    ; setter gave "a" "b" "e" "d").
    (click (css "#active"))
    (only dvui dvui-walk
      (host expect texts "row.item label" "a" "b" "d")
      (host fire task task "" @2)
      (host expect started 3))
    (click (css "#all"))
    (only dvui dvui-walk (host expect texts "row.item label" "a" "b" "d" "e"))
    (expect-checked (css "row.item checkbox" :nth 3) true)
    (expect-law)
    ; A visible item before a hidden one that is not the last: b done, so "active" shows a
    ; and d. The take-out take/put of `Lift.each` for a's task starter, through the keyed
    ; merge, gives "a" "d" "b" "e" (b jumps after d; checked); in place the order is kept.
    (only dvui dvui-walk (host toggle "row.item checkbox" @1))
    (click (css "#active"))
    (only dvui dvui-walk
      (host expect texts "row.item label" "a" "d")
      (host fire task task "" @0)
      (host expect started 4))
    (click (css "#all"))
    (only dvui dvui-walk (host expect texts "row.item label" "a" "b" "d" "e"))
    (expect-law)))
