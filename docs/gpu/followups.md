# Follow-ups found while writing docs/desktop (2026-11-20)

1. Add `Dvui.each_computed` (wrapper over `Lift.each_eq_computed`); update COOKBOOK/CONCEPTS that use Lift directly.
2. Give `core.Remote` `is_eq` so parts holding a `Remote` can use gated `each`/`focus` and `== Loading`.
3. improve-A: remove `focus_keyed` (done: Lift and Dvui in improve-A, Html in W6, the engine path in C1); `Lens.filtered/find/case/lawful`, `switch_on` not implemented (batch 3).
4. engine.zig (~line 1093) broken-promise messages name removed hint APIs (`on_input_at`, `on_click_at`, `on_shape`): point to `.quiet()`/`.keeps_items()`.
5. docs/desktop/TESTING.md §5: `Io.scripted` is used from effectful programs (tests/desktop/scripted), not `expect`.
6. Task nodes in rows of a plain `each` over a filtered lens hit take/put (crash or reorder): consider a startup check or making task starters use the read/write path. (Done: every item write of every `each` is read/write in place, BOINK_CONSOLIDATE RL2.)
7. DESIGN 9.3 step names are stale (`desktop-apps`, `desktop-sim`, ...); use build.zig's.
8. `BOINK_CA_FILE` must be absolute; relative path support or a clear error. (Done in batch 3C: relative paths, an error line.)
9. Cookbook `lookup.test.txt` script never run; run it in CI. (Done in batch 3C: `examples/desktop/lookup.*`, run by `desktop-test-sched`.)
10. `expect Style.new == {}` crashes `roc test` (monotype "guarded list invalidated"); reduce to a repro.
