# Upstream: roc-native-macos

| Item | Value |
|---|---|
| Repository | https://github.com/lukewilliamboswell/roc-native-macos |
| Licence | UPL 1.0 (`LICENSE-UPL`) |
| Commit used | the latest `main` on 2026-11-26 (2026-11-25, "Merge pull request #13 from lukewilliamboswell/init-simple"), 107 commits after `15f3a0e` of docs/TEMPLATE_TARGETS.md 1.4 |
| Step | T10 of docs/TEMPLATE_TARGETS.md 5.2; the rules are in its section 3.6. Rows are kept up to date with each later step (M2 to M20b); `main` is still `1b4142f` (checked 2026-11-28), so there is no re-import |
| Check | `scripts/macos-upstream-check.sh` (CI step `macos-upstream`) |

Commits (a taken file's header names either one):

- Commit: `1b4142f6f5ceea9915662bfb3568bdb12b0230c9` (the first import, the latest `main` of 2026-11-26)
- Commit: `0039172ee21a3c4ba0ce8ea326a69dbc15502186` (release 0.1.0, 2026-12-28)

## Status words

| Status | Meaning |
|---|---|
| kept | the upstream file as it is; a taken file has only the header line added (below) |
| changed | taken from upstream with changes; the note says which |
| dropped | not taken; the note says why |

Header line, the first line of each taken file (`#` in Roc):

```
// From roc-native-macos <commit>, UPL 1.0 (see platforms/macos/LICENSE-UPL)
```

## Files

| File here | Upstream path | Status | Note |
|---|---|---|---|
| `platforms/macos/LICENSE-UPL` | `LICENSE` | kept | with its copyright line; no header line |
| `platforms/macos/THIRD_PARTY_LICENSES.md` | `THIRD_PARTY_LICENSES.md` | changed | less the entries of the parts not taken (the list is in the file); the link to `LICENSE` is now `LICENSE-UPL` |
| `platforms/macos/host/Views.swift` | `host/Views.swift` | changed | the `ui-*` views, `applyAttr`, `sync`, AppKit events. The schema's tags have no `ui-` prefix (`vstack`); the applier (Applier.swift, step M2) gives the mirror's elements upstream's names (`ui-vstack`) once per PROTO record, so this file and the other taken files match on them unchanged. Step M6: the `window-start` and `view-rows` cases of `applyAttr` are removed (the windowed list is Lists.swift's C3 form). Visual fix: `ui-text` is created with `overflow` truncate-tail, upstream's default that its `Ui.text` always sends; a template that omits `overflow` otherwise got a wrapping label with no intrinsic width, stretched across a centered stack. Step M19: a surface's `onShaderStatus` dispatches the `shader` event at once, not on the next run loop turn: the status is settled at the batch's end, so the event is queued and is the next turn (Drawing.swift). Step M17: `appkitCount(...)` calls (`makeView`, `constraints`, `stringValue`) for the benchmark counters of the test build (a no-op in release) |
| `platforms/macos/host/Frames.swift` | `host/Frames.swift` | changed | stacks and their frame fast path (`Stack`, `framePlan`). Step M17: two `appkitCount("constraints")` calls (the benchmark counters of the test build; a no-op in release) |
| `platforms/macos/host/Lists.swift` | `host/Lists.swift` | changed | NSTableView lists (`ListBox`, `realize`). One comment: "a row template (`INST`)" is now "a row template" (`INST` is a roc-signals op code). Step M4: a batch's row changes are queued and made at its end, one update each, not inside one `beginUpdates` per batch (`queued`, `next`, `flush`; `updating` is gone): with automatic row heights, the `endUpdates` of two new rows not yet measured logged "reentrant operation in its NSTableView delegate" from inside AppKit (`NSTableRowHeightData _cacheRowSpansInRange:` nested in itself; run 46099467523). Step M6: the lazy list's table form (`numberOfRows` is the LAZY record's `len`; a row sends `focusin` and `focusout`, the pin). Step M16: `fadeOut`, a LEAVE row's removal fades out. Step M17: `appkitCount` calls for the counters of the test build |
| `platforms/macos/host/Layouts.swift` | `host/elements/Flow.swift` and `host/elements/Grid.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MC-S15: the placement rules of `FlowLayout` (`flow` and `grid`; upstream `ui-wrap` and `ui-grid`), with its own frame struct of doubles. The view holds the children with constraints in the window's Auto Layout, not with upstream's layout engine. Dropped: `line-align`, hit testing, the baseline. A grid column mode is `at-least` (upstream `auto-fill`). Step MC-S16: `form-grid` (upstream `ui-form-grid`) is an NSGridView, not upstream's grid rules. Kept: the trailing first column, first-baseline rows and the span of the last cell of a short row. Dropped: the `columns`, `column-spacing`, `row-spacing` and `baseline` words (one `spacing`) and the local menu's accessibility label |
| `platforms/macos/host/Tables.swift` | `host/elements/ColumnWidths.swift`, `host/elements/ColumnHeader.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MC-S18: `ColumnWidths` (the columns that share the room, the widths a person chose) with Double in place of CGFloat in its collections and sums, and `declare` by identifier; `ColumnHeader` as it is. Dropped: upstream's `ListColumn` declarations (one `columns` attribute), `remember:` with its own store (here `autosave` is AppKit's `autosaveName`), the head font. New: `TableColumns` (an NSTableColumn for each `column` child, the sort arrow of `sort`, the `sort` event with the column's place), `ListTable`, and the cells of a row in Lists.swift |
| `platforms/macos/host/Outline.swift` | `host/elements/Outline.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MC-S21: `OutlineBox` and `OutlineTable` (upstream `ui-outline`). Kept: the tree from the depths of the rows in pre-order (`indexRows`, a row is under the last row before it of one depth less, which must be an open branch), the data source over it, the rows opened and closed after each batch in order, and a disclosure that asks the app (`shouldExpandItem` and `shouldCollapseItem` are false while the user asks, and true while the host opens a row the app opened). Changed: a row's `branch` and `open` (Bool) in place of one `disclosure` word, the event `toggle` (`true` or `false`) in place of `disclose`, the selection model and columns of a `list` (MC-S18, MC-S19: `TableColumns`, `selection`, `selected`, `selectionchange` with places), Right and Left in `keyDown`. Dropped: upstream's row model (`RowModel`, `RowPresenter`, the row view pool, heights and focus loop), the press tracking, `style`, `tint`, `background`, `deselect`, the context menu of a row by its declaration (a row's `context-menu` is the host's, Menus.swift) |
| `platforms/macos/host/Tiles.swift` | `host/elements/Tiles.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MC-S22: `TilesBox` (upstream `ui-tiles`). Kept: the tile with its selection behind the content (`TileView`, `TileSelection`, the ring while the tiles have the keyboard), `TileItem`, `TileClip` (one tile wide), the collection (`TileCollection`: Return, the double click), the viewport and the arithmetic of the tiles in view (`columns`, `visibleBand`, the scroll to a place). Changed: `tile-width`, `tile-height` and one `spacing` in place of `tile-size`, `line-spacing` and `padding` (half a gap around the tiles); the selection model and events of a `list` (MC-S19: `selection`, `selected`, `selectionchange` with places, `select`, `activate`) in place of `select` and `deselect` requests; a lazy each (`Node.lazyEach`, `boink_engine_lazy_range`, `onrange`) in place of upstream's row model. Dropped: `RowModel`, `RowPresenter`, the request queue and press tracking, the focus loop, `background`, `tint`, `shape`, the release of views of tiles out of view, drag reorder |
| `platforms/macos/host/Hover.swift` | `host/Hover.swift` | kept | window-level tracking area, `ui-hover` |
| `platforms/macos/host/Assets.swift` | `host/Assets.swift` | changed | `Assets` lookup, `Picture` (`ui-asset-image`). Step M17: one `appkitCount("constraints")` call (the benchmark counter of the test build). Design 0010 step MC-S13: the fonts of `assets/fonts/` are registered with Core Text at the first `face` (upstream registers one file for each `Ui.font`). Step MC-S17: `Picture` also draws the file of a `src` URL, read off the main thread |
| `platforms/macos/host/Drawing.swift` | `host/Drawing.swift` | changed | step M19: the scene grammar (`Scene.parse`), a frame (`resolve`, `render`), `DrawingSurface` (`ui-surface`) with its trail bitmaps, `FrameClock`, `FrameLink`, `Overlay` (`ui-overlay`), `applyDrawingAttr`, `watchSurfaceSources`, `allSurfaces`, `Host.decimal`, and `Host.quote` and `Host.atom` (from `host/Dump.swift`). Core Graphics only: the Metal renderer, the shader programs and the AV timing are not taken (D12), so a surface with shader sources reports `fallback`; `ShaderRequest` is the sources and params of upstream SurfaceShaders.swift. The shader status is settled once per batch (`Host.settleSurfaces`, called by the applier), not on the next run loop turn. The spec steps (`drawingStep`: `frame`, `step-source`, `surfaces`, `probe`, `renderer`, `repaint`, `window-size`, `bench-surfaces`) are replaced by `frame`, `step-source`, `expect-surfaces` and `expect-scene` in host/test/Spec.swift; `sceneText` is the forms of `sceneForms` without the `space` line |
| `platforms/macos/host/SurfaceSource.swift` | `host/SurfaceSource.swift` | changed | the native sources a scene names (`SurfaceSources`) and the synthetic sources `synthetic.wave` and `synthetic.level`. Added: `AudioLevelSource` (`audio.level`) |
| `platforms/macos/engine/scene_eval.zig` | `host/Drawing.swift` | changed | step M19: a Zig port of `Scene.parse`, `DrawingSurface.resolve` and `sceneForms` (the step forms, in scene units) and of the synthetic sources of `host/SurfaceSource.swift`, for the Linux test host's `expect-scene` (linux_host.zig); no drawing |
| `platforms/macos/host/Host.swift` | `host/Host.swift`, `host/Model.swift`, `host/Runtime.swift` | changed | step M1: the `Host` class with the names the taken files use, `Node` and `Natural`, `fatal` and `halted`. Kept: the root page layout of `Host.init`, `fatal`, the shape of `Node` (its children are a plain array, without upstream's batched merge). New: the turns into `boink_engine.h` (module `BoinkEngine`), `dispatch` and `route` to a block's handler (C5), the host callbacks `boink_host_fatal` and `boink_host_log`, the entry, and stubs of `Bench`, `SpecScreen`, `DrawingSurface`, `Overlay`, `makeFileView` for later steps. Step M2: the batch (`apply`) moved to the applier (Applier.swift, new), the entry to App.swift; new: `stop`, `logLine`, the applier's state, the `#if BOINK_TEST` hooks of the test build's step mode (host/test/Steps.swift, new). Dropped: the command stream and its reader, the effect tables, the Roc runtime symbols (the adapter defines them). Step M19: the stubs of `DrawingSurface` and `Overlay` are gone (Drawing.swift); new: `dirtySurfaces`, and `start` drains the events its batch queued. Step M20a: `reportMedia` and the `NSApp.effectiveAppearance` observer (the media subscription). Still stubs: `Bench` (the benchmark's counters are `appkitCount` in the test build, not upstream's `ROC_BENCH`), `SpecScreen`, `makeFileView` (a fatal error: the file elements are step M13) |
| `platforms/macos/host/Menus.swift` | `host/app/Menus.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MS-M1: `buildStandardBar` and its helpers only, as `installStandardBar`. Dropped: Find, the sidebar, inspector, toolbar and development items, the app's own items and their mirror, the key dispatch of the host (AppKit's main menu takes the keys). New: the router's Go menu, a mark on the host's items for the step `menu-bar` (host/test/MenuSteps.swift, new). Step MS-M3: the menus of the `menu-bar`, `context-menu` and `menu-button` elements (`NodeMenu`, the sync of the bar) are the host's own |
| `platforms/macos/host/StatusItems.swift` | `host/window/StatusItems.swift`, `host/window/DockTile.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MS-SI1: `StatusItem` and the Dock tile with its progress bar (`DockTileView`). The items read their nodes and their menus are `NodeMenu`, not a property mirror. Dropped: asset icons, the virtual place of a run that no one sees. More than one Dock tile may be mounted: the last wins |
| `platforms/macos/host/Windows.swift` | `host/window/WindowFrame.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MS-W1: `WindowFrame`'s limits and clamp only. Dropped: the saved-frame descriptor, the nearest screen, `WindowPresentation` and `WindowDeclaration` (the attributes of `<window>` are in the grammar of `Mac.roc`). New: the page of each `<window>`, its attributes, its `activate`, `state` and `close` events |
| `platforms/macos/host/TextEditing.swift` | `host/elements/TextEditing.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MC-S9: `ScalarSelection` as it is (its first user is `aligned` and `preserving`, for the caret after a held value; the `selection` attribute of S11 takes the rest), and the marked text checks of `TextEditing` (no edit while the editor has marked text, the app's value held during a composition, the commit before disabling). Dropped: the turn queue, the text history and undo steps, the corrections, the token field and the selection events; the hold is a `TextEditing` per composition (`Host.compositions`) and the checks are in `textChanged`, `holdsValue` and `endComposition`. New: a cancel waits one pass of the run loop, so a cleared preedit and a commit are one commit; `composingKeys` for the shortcuts. Step MC-S10: the recovery sheet `LostText`, after `host/window/LostEdit.swift` of the same commit. Dropped: the sheet made of page nodes, the hidden window for a page with none, the labels of `editable-text` and tokens (their drafts came with step MC-S11). New: an `NSWindow` of its own, `keepLostTexts` at a REMOVE, the quit and close refusals |
| `platforms/macos/host/TokenInput.swift` | `host/elements/TokenField.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MC-S11: the `TokenText` objects, the read of the editor that keeps typed text apart from tokens, and the draft kept beside a written value. Dropped: the turn queue and whole-list edit corrections, completions, the `typing` event, the height of wrapped lines, tints and bezels |
| `platforms/macos/host/EditableText.swift` | `host/elements/EditableText.swift` of the same commit | changed | step MC-S11: `EditableLabel` (begin, commit, cancel, the draft of a removed label). Dropped: the turn queue, a draft that survives the move of its row, Tab to the next label of a list, composed edits committed by a click elsewhere. New: the click on a selected row is in the label, not in the list |
| `platforms/macos/host/Selection.swift` | the `selection` of `caret_field` (`platform/Ui.roc`, `host/elements/TextEditing.swift`) of the same commit | changed | step MC-S11: two attributes of the plain text field and text area, in place of one `TextState` |
| `platforms/macos/host/Looks.swift` | `host/elements/BoxBackdrop.swift`, `host/window/Look.swift` of commit `0039172ee21a3c4ba0ce8ea326a69dbc15502186` | changed | design 0010, step MC-S12: the backdrop of a box (`BoxBackdrop`: a material, a gradient, a shadow, lines on single sides, dashes over a material or a gradient) and the look words. The words are those of `Mac.roc`: `material`, `gradient` and `shadow` are attributes of their own, not fills, and a gradient has two colours and an angle. A shadow is Core Animation's, with the outline of the box cut out by a mask, in place of upstream's shared picture. Lines on single sides have one colour. Dropped: `BoxInside` (a box here does not clip its child), the other faces of `Look.swift`. Step MC-S13: `ToggleButton` (the tint of a checkbox or radio button, after `host/elements/ButtonKind.swift`), the system designs (after `host/drawing/SurfaceText.swift`) and the `tint` of controls |
| `platforms/macos/host/App.swift` | `host/App.swift` | changed | step M2 (A1, A2): `HostWindow`, `AppDelegate` (window, start, refit on a screen change, teardown) and `Main` (the standard menu bar of Menus.swift, design 0010 step MS-M1; before it, a menu with Quit and an Edit menu). Dropped: Reload and Command-R (decision O6), `ROC_APPEARANCE` (replaced by `BOINK_APPEARANCE` of the test build, step M20a), the spec run (host/test/Spec.swift, step M3), the benchmark (counters in the test build, step M17; timing by `BOINK_TIMING`), `retire`. New: the test build's step mode (`BOINK_STEPS`) |
| `packages/macos/Mac.roc` | `platform/Ui.roc` | changed | the 22 look types and 22 view `*_word` encoders (and `hex6`), with 5 of their `expect`s (T10, then in `Words.roc`); T11 merged them into the vocabulary module `Mac` and added the `View.node` builders with typed props, the shortcut keys (C4: `Shortcut`, `keys_word`, `shortcut_word`), `FieldBezel` and `choices_word` (upstream wrote these two inline), and 5 `expect`s. Step M19: the drawing types (`Point`, `Area`, `Number`, `Segment`, `Shape`, `Pen`, `Mark`, `Space`, `Pacing`, `Trail`, `ShaderStage`, `ShaderError`, `ShaderStatus`) and encoders (`space_word`, `pacing_word`, `trail_word`, `number_word`, `scene_word` (upstream `scene_text`), the mark, shape and segment words, `shader_status`, `shader_error`), with upstream's 3 `expect`s; new: `params_word` (upstream `shader_params_text` of the one `Shader` prop, which here is three attributes), `OverlayVertical` and `overlay_vertical_word` (upstream writes the overlay's `vertical` inline). Changes: one type module `Mac` (upstream: types in `Ui`, encoders private at the top level); calls between encoders are `Mac.name(...)`; an encoder's parameter is `look` where its upstream name is now a prop of `Mac` (`color`, `size`). The upstream builders (`Engine.element`, `Signal` props) are not taken: the builders here are new. Design 0010, step MC-S12: `Length.FillAtMost` (upstream), `Border.Sides` (one colour; upstream has one per side), and `Shadow`, `Material`, `Gradient` with `shadow_word`, `material_word`, `gradient_word` (upstream has these in its box props) |
| none | `host/Keys.swift` | dropped | C4: upstream `Keys` decodes roc-signals keymaps (`Keymap`, PROP rows 4 and 5 `keymap-down` and `keymap-up`, prevent, document handlers); boink has no keymaps. T11 made the new key design: a `shortcut` element with a typed `keys` attribute (`packages/macos/boink.zon`, docs/BOINK_SCHEMA.md 21.2) |
| `platforms/macos/host/Files.swift` | `host/Files.swift` | changed | steps M11 and M13: kept `makeFileView`, `pickFiles` (NSOpenPanel as a sheet) and `DropZoneView` (the dashed outline, the accent while targeted), with `multiple` and `types` (extensions) read from the element. New: the app's local store in UserDefaults (`loadStorage`, `boink_host_storage_write`; a test build never touches the defaults), the save panel answering the task (`boink_host_save`, `boink_engine_save_done`), the `files` event payload of `Ctx.picked`, security-scoped access kept for each picked URL. Kept `mimeType`. Dropped: the `Box(U64)` handle table, the file jobs on a background queue (the engine has them, F1). Deviations F1 to F3 below |
| `hostlib/store.zig` | `host/Files.swift` | new | steps M11 and M13 (moved from `platforms/macos/engine/` in ST1a, shared with the native hosts that keep their store in Zig): the store (local and session maps) and the table of picked files (64 at most, as upstream's `handleCapacity`), reads, ranges, digests and URLs; a test run's saves |
| `platforms/macos/host/Http.swift` | `host/Http.swift` | changed | step M12: URLSession off the main thread (a private serial `OperationQueue` for the delegate, an answer handed back with `DispatchQueue.main.async` as a turn of its own), with the engine's task layer (`boink_host_http_start`, `boink_host_http_cancel`, `boink_engine_http_done`) in place of upstream's effect protocol; the timeout is the scheduler's. |

## Upstream parts not taken

| Upstream | Why |
|---|---|
| `host/Templates.swift`, `host/Engine.swift`, `host/RocGlue.swift`, `host/roc_swift_abi.h`, `glue/SwiftGlue.roc`; the rest of `host/Host.swift`, `host/Model.swift` and `host/Runtime.swift` | the roc-signals wire, its node mirror and the Roc glue; the `boink_engine_*` C header, `Host.swift` and the applier (step M2, `Applier.swift`) replace them |
| `platform/` other than the `*_word` encoders (`Engine.roc`, `Wire.roc`, `Worker.roc`, `Layout.roc`, `main.roc`, `Hosted.roc`, `Effects.roc`, `Files.roc`, `Audio.roc`) | roc-signals facades and the upstream platform; T12 writes `platforms/macos/main.roc` |
| `platform/Ui.roc`: `shader_source` and the `Shader` type | step M19: a surface takes its stages as three attributes (`shader-warp`, `shader-composite`, `shader-params`), so a template passes each as it is |
| `host/SurfaceMetal.swift`, `host/SurfaceShaders.swift`, `host/AVTiming.swift` | the Metal renderer and the shader stages (D12), and the frame pacing measures: not built; a surface draws with Core Graphics and reports `fallback` for shaders. Design 0010 keeps these Metal parts out by decision: `gpu-surface` covers custom pixel work |
| `host/Audio*.swift` | audio (D9): needs the ports (D8); not built |
| `host/Effects.swift`, `host/Ports.swift`, `host/Runtime.swift` | effects: the timers, HTTP and tasks are the engine's (`tasks.zig`, `Http.swift` above); files and storage are `hostlib/store.zig` and `Files.swift` (above); ports are step M19 d |
| `host/Workers.swift`, `platform/Worker.roc` | step M18: the pool, the threads and the stop and crash containment are the engine's (`platforms/macos/engine/workers.zig`, new), the Roc API is `platforms/macos/Worker.roc` (new, upstream's names where they fit); `host/Workers.swift` here is new (the main-thread wake only). The deviations are listed below |
| `host/Boot.swift`, `host/Bench.swift`, `host/Dump.swift`, `host/Script.swift`, `host/Spec.swift`, `host/Simulated.swift` | not taken. Spec runs are `host/test/Spec.swift` (step M3, new, on the canonical step lines of `packages/spec`), the benchmark is the `appkitCount` counters and `BOINK_TIMING` (step M17), simulated HTTP is `stub-http` in the test entries (M12). The tree dump of the test build's step mode (host/test/Steps.swift) is the Linux test host's form (decision O5), not `Dump.swift`'s |
| `host/interfaces.json`, `host/PROVENANCE.md`, `link-inputs.lock.json` | the `.tbd` link stubs (open question O3 of docs/BOINK_MACOS_HANDOVER.md) |
| `examples/`, `bench/`, `tests/`, `cli/`, `scripts/`, `docs/`, `sbom/` | the examples are written again as boink apps (handover doc 3.1) |

## Files written here

Not taken from upstream, with no row above: the code is new, in the places where upstream has a counterpart or none.

| File here | Step | Content |
|---|---|---|
| `platforms/macos/host/Applier.swift` | M2 | the records of `boink_engine.h` applied to the node mirror and the views (replaces upstream's `Host.apply` and its command stream) |
| `platforms/macos/host/Shortcuts.swift` | M7 | the matcher of the `shortcut` element (C4; replaces upstream's `Keys.swift`) |
| `platforms/macos/host/Pointer.swift` | EV7 | the ten pointer events of `core.Input`: one local event monitor, the typed wire, capture, lock, pen, samples and the click order of a control (G4) |
| `platforms/macos/host/Anim.swift` | M16 | the Core Animation player of INTRO, LEAVE, REVIVE and FLIP (upstream plays no animation) |
| `platforms/macos/host/Folders.swift` | 0010 | the folder panel and the security-scoped bookmarks of core `Files` (`boink_host_folder`); upstream has no folders |
| `platforms/macos/host/Desktop.swift` | 0010 | open a URL or a path, the notification requests, and reveal in Finder, Quick Look (`QLPreviewPanel`) and open of a file of core `Files` |
| `platforms/macos/host/Workers.swift` | M18 | the main-thread wake of the worker pool (deviations below) |
| `platforms/macos/host/Dev.swift` | D3 | dev mode (`boink dev`): the window's frame restored, the poll of the engine's dev mode, the save on SIGTERM (upstream's Reload and Command-R are dropped, decision O6) |
| `platforms/macos/host/test/Steps.swift`, `Editing.swift`, `UndoProbe.swift`, `TabProbe.swift`, `Spec.swift` | M2 to M17 | the test build's step mode and spec mode (upstream's counterparts are `Script.swift` and `Spec.swift`, not taken) |
| `platforms/macos/engine/` | T13, M0 to M18 | the Zig engine adapter and the Linux test host; `scene_eval.zig` has a header line (a port of `Drawing.swift`, row above) |
| `platforms/macos/host/AnimTurn.swift` | M16 | where a new play starts when it takes over from a running one (no AppKit, tested on Linux) |
| `platforms/macos/host/Choices.swift` | 0010 | `switch`, `radio`, `stepper` and the `step` of a `slider` |
| `platforms/macos/host/Fields.swift` | 0010 | `secure` and `autofill` of `text-field`, and `search-field` and `combo-box` |
| `platforms/macos/host/Groups.swift` | 0010 | `link`, `meter`, `progress spinner`, `group-box`, `disclosure`, `tabs` and `tab` |
| `platforms/macos/host/Pickers.swift` | 0010 | `date-picker`, `time-picker` and `color-picker` |
| `platforms/macos/host/Dialogs.swift` | 0010 | `dialog` (NSAlert) and `sheet` |
| `platforms/macos/host/Popovers.swift` | 0010 | `popover` (NSPopover) |
| `platforms/macos/host/Toolbar.swift` | 0010 | `toolbar` and its items (NSToolbar) |
| `platforms/macos/host/Panes.swift` | 0010 | `split` and `panes` (NSSplitView, NSSplitViewController) |
| `platforms/macos/host/DragSource.swift` | 0010 | `drag-source`: the drag of a file out of the app |
| `platforms/macos/host/Paste.swift` | 0010 | `<boink:paste>` and `<boink:open>` |
| `platforms/macos/host/Clipboard.swift` | 0010 | core `Clipboard` on the general pasteboard |
| `platforms/macos/host/Media.swift` | 0010 | core `Media`: microphone, camera, recordings and sounds on AVFoundation |
| `platforms/macos/host/Notify.swift` | 0010 | core `Notify` and the clicks of `<boink:notification>` |
| `platforms/macos/host/Print.swift` | 0010 | core `Print`: the print panel and PDF |
| `platforms/macos/host/Region.swift` | 0010 | core `Region` and `<boink:region>` |
| `platforms/macos/host/Router.swift` | FM11, RT6 | the router of the host: back, forward, scroll position and focus |
| `platforms/macos/host/Deeplink.swift` | RT13 | the URL schemes of deep links |
| `platforms/macos/host/FrameLoop.swift` | GPU | the display link of the frame loop of core `Frame` |
| `platforms/macos/host/GpuSurface.swift` | GPU15 | `gpu-surface`: the CAMetalLayer of core `GpuDevice.surface!` |
| `platforms/macos/host/test/MenuSteps.swift`, `PaneSteps.swift`, `StatusSteps.swift`, `ToolbarSteps.swift`, `Window.swift`, `Accessibility.swift` | M2, 0010 | the steps and checks of the test build for menus, panes, status items, toolbars, windows and accessibility |
| `platforms/macos/Worker.roc` | M18 | the worker API (upstream's `platform/Worker.roc`, not taken) |
| `platforms/macos/engine/svc_sqlite.zig` | design 0010, MV-SV23 | SQLite (`Io` kinds 220 to 226) on `hostlib/sqlite` with the system `libsqlite3` (upstream has no SQLite) |
| `packages/macos/MacAnim.roc` | M15 | the animation engine of the macOS schema (no upstream counterpart) |

## Surface and overlay (step M19): deviations

| # | Deviation | Why |
|---|---|---|
| S1 | Core Graphics only: no Metal renderer, no shader programs, no AV timing; a surface with shader sources reports `fallback` | D12: the Metal files are not taken |
| S2 | A surface's `shader` prop (one `Shader` value) is three attributes, `shader-warp`, `shader-composite` and `shader-params` | a template passes each as it is |
| S3 | The shader status is settled once at the end of each batch (`Host.settleSurfaces`) and its event queued, not on the next run loop turn | a driven run never reaches a run loop turn between steps; the event is the next turn in every run |
| S4 | The spec steps of upstream's `drawingStep` (`frame`, `step-source`, `surfaces`, `probe`, `renderer`, `repaint`, `window-size`, `bench-surfaces`) are `frame`, `step-source`, `expect-surfaces` and `expect-scene` | no pixel probes, no renderer choice (bad fits for a runner) |
| S5 | `expect-scene` compares the step forms of `sceneForms` without the `(space :fit ...)` line | the line depends on layout (decision O5) |
| S6 | The Gallery mode of the visualizer, the player and the starter are not ported | audio, ports and files (M13, M19 b and d) |

## Workers (step M18): deviations

Upstream runs a job in a Roc instance of its own on a worker thread (its own heap, handle
table and prepared state) and moves the input and the answer as bytes. Here a job is a pure
Roc function and its input, run on a worker thread of the engine (`engine/workers.zig`) on a
fiber of that thread, sharing the process heap: the Roc runtime counts references atomically
for every value a host may see, so the shared input and answer are safe (the evidence is in
the M18 design, `.tmp/design/macos-m18.md` section 2). What is the same: the pool and its
limit (cores less one, 1 to 8; `BOINK_WORKERS`; the spec step `worker-pool N`), the FIFO
queue, a stop at the next allocation, `on_cancel: Finish` (runs on, its answer dropped; ten
minutes at most), the timeout from the request, a crash that loses only its job, and the ten
counts of `expect-workers`.

| # | Deviation | Why |
|---|---|---|
| W1 | No heap per worker: what a stopped or crashed job allocated leaks (upstream frees the instance's whole heap). Only `pf.Worker`: the byte jobs and services of `core.Worker` (hostlib/jobs) each have a heap of their own since design 0010 step SV28 (`hostlib/jobs/heap.zig`), freed whole at a stop, a crash or the drop of the answer, with the limit `memory_mib` | the job shares the process heap with the page; its allocations cannot be told apart without a header on every allocation of the app |
| W2 | The input and the answer are shared Roc values, not bytes through the `Wire` codec: no `TooDeep`, `NanKeys` | there is no codec on this platform, and sharing is safe with atomic counts |
| W3 | No preparations (`Worker.preparation`, kind 8), no file jobs (`Files.build!`, `File.read!`), no `TooManyFiles`; the example has no file panel. Only `pf.Worker`: `core.Worker` gives a picked file to a service with `fold_file!` (step SV27) | a job is pure (W5): picked files (M13) are read by the page's tasks, not by a job |
| W4 | A job that overflows its stack without an allocation ends the app (a canary in `roc_alloc` catches one that allocates). So does a release by the worker thread (the thunk of a lost or unstarted job, an answer nobody takes) that needs more than the job's 16 MiB fiber stack: the thread releases on that fiber, not on its own 512 KiB stack | the guard's signal handler knows only the main thread's fibers |
| W5 | A `pf.Worker` job is pure: it calls no hosted function (upstream: files and builders in a job) | a worker thread must not reach the scheduler or Swift |
| W6 | A spec checks a timeout with `advance` on the fake clock (upstream: real time in `await-work`) | runner checks do not depend on wall-clock timing. An answer enters the engine only at `await-work` in a test build, so a job is still running when the clock passes its deadline, in every run |
| W7 | The specs check texts and counts, not upstream's laid-out `expect-dump` | decision O5 |
| W8 | The API: `Worker.submit!`, `Worker.await!` and `Worker.ask!` in an `Io` task, with `{ name, timeout_ms, on_cancel }`; upstream's `Worker.task(...)` registrations and `task.ask(input)` at an `Engine.watch_latest` site. A site's supersede and dispose are the asking task's cancel (a `latest!` key, `ctx.cancel!`, its block going) | boink has tasks, not sites |
| W9 | Specs ported: `cancel.scm`, `policies.scm`, `crash.scm`, `draw.scm`, `quit.scm`. Not ported: `file.scm` (W3), `demo.scm` (a recorded demo with real waits) | |
| W10 | A stopped job that never allocates runs on: its thread leaves the pool (`live` drops) but counts toward the limit until it ends, so a new job waits in the queue rather than starting a thread past the limit (upstream discards the instance and its thread is replaced at once). Spec: `examples/macos/worker_limits/specs/spin.scm` | a thread cannot be ended from outside, and a job that never allocates never sees its stop flag; without the count, canceling such jobs again and again starts threads without bound, each spinning a core |

### Files (M11, M13)

| # | Deviation | Why |
|---|---|---|
| F1 | A picked file's reads, digests and saved copies run on the IO pool of the native hosts (`hostlib/io`, `engine/svc_io.zig`), not on a Swift queue (upstream: a concurrent background queue). A spec's file in memory is read at once | the engine owns the handles, and the pool is shared with DVUI. A whole read over 256 MiB is `TooLarge` (a range reads less); a digest reads the file in 64 KiB chunks, with no size bound (MC7). The folder calls of core `Files` (step SV12, `engine/svc_folders.zig`) use the same pool |
| F2 | A handle, of a file or of a folder, is a number the engine gives (`boink_engine_file_add`) and lives until `Ctx.release_file!` or a fresh start (upstream: a `Box(U64)` that Roc's reference count frees) | the core design (`.tmp/design/core-storage-files.md`): the same handle on every platform. `Files.remember!` keeps a security-scoped bookmark, which `Files.recall!` turns into a new handle (design 0010, `Folders.swift`) |
| F3 | A save answers the task (`Saved(path)`, `Dismissed`, a failure) and the spec mode records it with no panel (`expect-saved`); upstream's save has no result | the core `save_file!` and `save_copy!` |

## Names the taken files use but do not define

The taken Swift files are extensions of upstream's `Host` class and read its node mirror. `Host.swift` (step M1) supplies these names; the stubs end at the step named.

| Name | Upstream file | Used by | In `Host.swift` |
|---|---|---|---|
| `Host`, `dispatch`, `send`, `route`, `applying`, `halted`, `bench`, `window` | `host/Host.swift` | all five | real (`bench` is nil) |
| `Node`, `Natural` (attrs, listeners, children, view) | `host/Model.swift` | all five | real |
| `Bench` | `host/Bench.swift` | `Hover.swift`, `Host.swift` | `Bench.now()` only; no counters (those are `appkitCount`) |
| `DrawingSurface`, `Overlay`, `applyDrawingAttr`, `watchSurfaceSources` | `host/Drawing.swift` | `Views.swift` | real since M19 (Drawing.swift) |
| `makeFileView` | `host/Files.swift` | `Views.swift` | real since M13 (Files.swift) |
| `SpecScreen`, `driven` | `host/Spec.swift` | `Views.swift`, `Hover.swift` | `driven` real (`BOINK_SPEC`); `SpecScreen` a stub |
| `fatal` | `host/Runtime.swift` | `Hover.swift` and others | real |
| `materialize` | `host/Host.swift` | `Lists.swift` | real: nothing to build (C2) |

## Taking more from upstream

Use the same rules: the header line with the new commit, a row in the table of Files. If the commit changes, change the `Commit:` line and the header line of every taken file together; `scripts/macos-upstream-check.sh` fails when they differ.
