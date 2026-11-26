# Upstream: roc-native-macos

| Item | Value |
|---|---|
| Repository | https://github.com/lukewilliamboswell/roc-native-macos |
| Licence | UPL 1.0 (`LICENSE-UPL`) |
| Commit used | the latest `main` on 2026-11-26 (2026-11-25, "Merge pull request #13 from lukewilliamboswell/init-simple"), 107 commits after `15f3a0e` of docs/TEMPLATE_TARGETS.md 1.4 |
| Step | T10 of docs/TEMPLATE_TARGETS.md 5.2; the rules are in its section 3.6 |
| Check | `scripts/macos-upstream-check.sh` (CI step `macos-upstream`) |

Commit: `1b4142f6f5ceea9915662bfb3568bdb12b0230c9`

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
| `platforms/macos/host/Views.swift` | `host/Views.swift` | kept | the `ui-*` views, `applyAttr`, `sync`, AppKit events |
| `platforms/macos/host/Frames.swift` | `host/Frames.swift` | kept | stacks and their frame fast path (`Stack`, `framePlan`) |
| `platforms/macos/host/Lists.swift` | `host/Lists.swift` | changed | NSTableView lists (`ListBox`, `realize`). One comment: "a row template (`INST`)" is now "a row template" (`INST` is a roc-signals op code) |
| `platforms/macos/host/Hover.swift` | `host/Hover.swift` | kept | window-level tracking area, `ui-hover` |
| `platforms/macos/host/Assets.swift` | `host/Assets.swift` | kept | `Assets` lookup, `Picture` (`ui-asset-image`) |
| `packages/macos/Mac.roc` | `platform/Ui.roc` | changed | the 22 look types and 22 view `*_word` encoders (and `hex6`), with 5 of their `expect`s (T10, then in `Words.roc`); T11 merged them into the vocabulary module `Mac` and added the `View.node` builders with typed props, the shortcut keys (C4: `Shortcut`, `keys_word`, `shortcut_word`), `FieldBezel` and `choices_word` (upstream wrote these two inline), and 5 `expect`s. Changes: one type module `Mac` (upstream: types in `Ui`, encoders private at the top level); calls between encoders are `Mac.name(...)`; an encoder's parameter is `look` where its upstream name is now a prop of `Mac` (`color`, `size`). The upstream builders (`Engine.element`, `Signal` props) are not taken: the builders here are new |
| none | `host/Keys.swift` | dropped | C4: upstream `Keys` decodes roc-signals keymaps (`Keymap`, PROP rows 4 and 5 `keymap-down` and `keymap-up`, prevent, document handlers); boink has no keymaps. T11 made the new key design: a `shortcut` element with a typed `keys` attribute (`packages/macos/boink.zon`, docs/BOINK_SCHEMA.md 21.2) |

## Upstream parts not taken

| Upstream | Why |
|---|---|
| `host/Host.swift`, `host/Model.swift`, `host/Templates.swift`, `host/Engine.swift`, `host/RocGlue.swift`, `host/roc_swift_abi.h`, `glue/SwiftGlue.roc` | the roc-signals wire, its node mirror and the Roc glue; T13 and T14 replace them (`Applier.swift`, the `boink_engine_*` C header) |
| `platform/` other than the `*_word` encoders (`Engine.roc`, `Wire.roc`, `Worker.roc`, `Layout.roc`, `main.roc`, `Hosted.roc`, `Effects.roc`, `Files.roc`, `Audio.roc`) | roc-signals facades and the upstream platform; T12 writes `platforms/macos/main.roc` |
| `platform/Ui.roc`: `space_word`, `pacing_word`, `trail_word`, `number_word`, the scene, shader and surface encoders, and their 3 `expect`s | drawing surfaces (`ui-surface`) are not in T10 |
| `host/Drawing.swift`, `host/Surface*.swift`, `host/Audio*.swift`, `host/AVTiming.swift` | drawing surfaces, Metal shaders and audio: not in T10 |
| `host/Effects.swift`, `host/Http.swift`, `host/Files.swift`, `host/Ports.swift`, `host/Workers.swift`, `host/Runtime.swift` | effects: stage 1 (timers) is T14, stage 2 is T17 |
| `host/App.swift`, `host/Boot.swift`, `host/Bench.swift`, `host/Dump.swift`, `host/Script.swift`, `host/Spec.swift`, `host/Simulated.swift` | app start, benchmark counters, spec runs: T14 and T17 |
| `host/interfaces.json`, `host/PROVENANCE.md`, `link-inputs.lock.json` | the `.tbd` link stubs (open question O3 of docs/BOINK_MACOS_HANDOVER.md) |
| `examples/`, `bench/`, `tests/`, `cli/`, `scripts/`, `docs/`, `sbom/` | the examples are written again as boink apps (handover doc 3.1) |

## Names the taken files use but do not define

The taken Swift files are extensions of upstream's `Host` class and read its node mirror. They do not compile alone. T14 supplies these names or changes the calls.

| Name | Upstream file (not taken) | Used by |
|---|---|---|
| `Host`, `dispatch`, `send`, `route`, `applying`, `halted`, `bench`, `window` | `host/Host.swift` | all five |
| `Node`, `Natural` (attrs, listeners, children, view) | `host/Model.swift` | all five |
| `Bench` | `host/Bench.swift` | `Hover.swift` |
| `DrawingSurface`, `Overlay` | `host/Drawing.swift` | `Views.swift` |
| `makeFileView` | `host/Files.swift` | `Views.swift` |
| `SpecScreen`, `driven` | `host/Spec.swift` | `Views.swift`, `Hover.swift` |
| `fatal` | `host/Runtime.swift` | `Hover.swift` and others |

## Taking more from upstream

Use the same rules: the header line with the new commit, a row in the table of Files. If the commit changes, change the `Commit:` line and the header line of every taken file together; `scripts/macos-upstream-check.sh` fails when they differ.
