# Scheduled: performance pass on the limits of ROC_SHPADOINKLE_WITH_SIGNALS.md 8.1

Status: scheduled 2026-11-21 by the user. Starts after the planned Blitz desktop milestones (M5 to M7 of
`docs/gpu/blitz-design.md`) are done. Source: `docs/ROC_SHPADOINKLE_WITH_SIGNALS.md` 8.1, "Performance
limits after the planned steps".

## Order

1. **E8, first.** The `switch` template cache (`hostlib/engine/engine.zig` `branchTemplate`) never shrinks,
   and a lookup is a linear scan. shpc lowers `{#key e}` to `Switch(e, |_| ...)`, so a key with many values
   compiles the same branch once per value and keeps it until exit.
   - `{#key}` becomes a remount that keeps one template (the branch does not read the key).
   - `switch` gets a hash map, and frees the entries no live block uses.
   - Tests: a long run of distinct keys, checking that memory stays flat (`heap_live`, live templates) on
     web and desktop; a lookup cost check.
   - The `{#key}` lowering is in shpc (`zig/shpc`, `docs/SHPC_DESIGN.md` 4.3); coordinate with the session
     that owns shpc.
2. **D1, D2.** The desktop resolve costs as much as the mounted document, and only `each_window` lists are
   culled. D1 needs an incremental resolve in Blitz: an upstream-first patch, in the Blitz patch series.
3. **E3.** A root write to some rows of a large list is O(n), plus a list copy with gates.
4. **E2.** Hand-written views, replies and subscriptions stay on the scope rule.
5. The other rows (E1, E4 to E7, E9 to E11, D3 to D6): address the ones with a cheap fix. Record the
   others as accepted, with the reason.

Each step: measured before and after, a test that fails without the fix, full CI green, and 8.1 updated.
