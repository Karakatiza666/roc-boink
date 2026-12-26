# plugin-rocco (not built yet)

Not built yet. This folder is a marked stub for the 0.0.9 release: it has no `.roc` file, so no
build, test, format or release step reads it. Its release artifact is `plugin-rocco`
(the `plugin-rocco` name in a Talon registry, `roc-boink/plugin-rocco`), and its `Build.roc` alias is `rocco`.

## The plan

One Roc build plugin, `RoccoPlugin.plugin`, that depends on `packages/plugin` only. An app
names it in its `Build.roc`:

```roc
plugins: [
	BoinkPlugin.use(RoccoPlugin.plugin, { schema: "World.rbgame", step_hz: 120, imports: [Tiled, Csv], pixels_per_unit: 16 }),
]
```

- Own formats: `.rbgame`, `.rblevel`, `.rbscript`, `.rbtable`, `.rbtalk`, `.rbtext`, `.rbanim`, `.rbmat`. Claimed always. These come from the design of `rb-author` (moved here from rocconstein; the names may change to `.rc*` when the authoring work starts).
- Importers: Tiled, LDtk, glTF, CSV. Each is claimed only when listed in the `imports` option (default: none), so an app with its own `.csv` or `.gltf` plugin keeps those extensions.
- Asset bundling: pack manifests, handle unions and cross-checks are pure Roc. Atlas packing, mesh packing and content hashes need binary input and asset outputs in Boink (BR2, BR3).
- Build-time lint: runs `lint` of rocconstein on the reified systems, when `lint` exists.
- Generated code imports the rocconstein modules by the app's aliases (an option, `aliases : { core : Str, input : Str, ... }`), so the plugin needs no rocconstein package.

Why one plugin and not two: the options are the plugin's own record type, a plugin runs only on
the files it claims, the cache key is the same for one or two plugins, and the `imports` option
covers the one real conflict (common extensions).

## Status

Stub only. Nothing here is implemented: no `RoccoPlugin.plugin`, no importers, no bundling.
