# Performance pass on the limits of BOINK_SIGNALS.md 8.1 (done)

Status: done 2026-11-22 (see "Outcome" below). Scheduled 2026-11-21 by the user, to start after the planned Blitz desktop milestones (M5 to M7 of
`docs/gpu/blitz-design.md`) were done. Source: `docs/BOINK_SIGNALS.md` 8.1, "Performance
limits after the planned steps".

## Order

1. **E8, first.** The `switch` template cache (`hostlib/engine/engine.zig` `branchTemplate`) never shrinks,
   and a lookup is a linear scan. boink lowers `{#key e}` to `Switch(e, |_| ...)`, so a key with many values
   compiles the same branch once per value and keeps it until exit.
   - `{#key}` becomes a remount that keeps one template (the branch does not read the key).
   - `switch` gets a hash map, and frees the entries no live block uses.
   - Tests: a long run of distinct keys, checking that memory stays flat (`heap_live`, live templates) on
     web and desktop; a lookup cost check.
   - The `{#key}` lowering is in boink (`zig/boink`, `docs/TEMPLATES_DESIGN.md` 4.3); coordinate with the session
     that owns boink.
2. **D1, D2.** The desktop resolve costs as much as the mounted document, and only `each_window` lists are
   culled. D1 needs an incremental resolve in Blitz: an upstream-first patch, in the Blitz patch series.
3. **E3.** A root write to some rows of a large list is O(n), plus a list copy with gates.
4. **E2.** Hand-written views, replies and subscriptions stay on the scope rule.
5. The other rows (E1, E4 to E7, E9 to E11, D3 to D6): address the ones with a cheap fix. Record the
   others as accepted, with the reason.

Each step: measured before and after, a test that fails without the fix, full CI green, and 8.1 updated.

## Outcome

All steps are done. Details and numbers are in the rows of 8.1.

| Step | Commits | Result |
|---|---|---|
| 1. E8 | ecdc97f, 3a85019, 928cd7b (engine, boink); 853403d, f845a86 (desktop) | Fixed. `{#key}` remounts one template. The switch cache is hashed and keeps at most 16 unused entries. 3000 key changes leave live templates and memory flat on web and desktop. The desktop frees branch op lists (`dropLowered`) and checks that the engine heap is 0 after exit in every ui script. |
| 2. D1, D2 | 853403d | D1 fixed with Blitz patches 0015 to 0018. At 10k rows, the resolve after a change went from 13 to 16 ms to about 2 ms, and the no-change resolve from 11 ms to under 1 µs. D2 is reworded to what still grows with the document: mount, per-sibling passes, tables, paint of visible containers, AccessKit. D4 accepted. |
| 3. E3 | a631722 | Accepted: O(changed) would need the key list that 4.6 rejected. Every 10th row at 10k rows: 30,002 hole calls, about 7.5 ms. |
| 4. E2 | a631722 | Template subscriptions refresh with their handler's mode and write set (stress, release-ops: 4,387 to 4,071 hole calls). The rest is accepted. |
| 5. Other rows | 2cd6547 | E7 already had its fix since boink M4 and now has a test (examples/outer_tpl, tests/e2e/outer_test.roc: 1.8 ms to under 0.1 ms per keystroke). E1, E4, E5, E9, E10, E11 accepted (E6 was already). D3, D5, D6 stay accepted. |

Open then: the desktop engine was built without read and write sets (`sets`), so desktop subscriptions and EachBy fingerprints refreshed all fields. Closed: the desktop engine has sets by default (`BOINK_ENGINE_SETS`, `platforms/desktop/host/build.rs:10`; option since W1, `docs/BOINK_WRITES.md`), and the fingerprint is gone since C2 (`docs/BOINK_CONSOLIDATE.md`).
