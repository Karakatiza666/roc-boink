# rocco

The adapter from the [rocconstein](https://github.com/Karakatiza666/rocconstein) game packages to the Boink APIs `Frame`, `GpuDevice`, `Render` and `Worker`. The release artifact is `rocco` (bundle `rocco-<hash>.tar.zst`; `roc-boink/rocco` in a Talon registry). Apps import it as `rocco`.

| Module | Content |
| --- | --- |
| `RoccoFrame` | the `Frame.Spec` of a loop, the labels of a game, the `Frame.Out` of a turn, and the copy of draw commands into the frame's command list |
| `RoccoGpu` | the device and surface, the GPU objects of `Solid` and `Sprites` scenes, the resize loops, and the error line of a load task |
| `RoccoWorker` | the physics service of `phys-worker` and how a load task opens it |
| `RoccoInput` | `Mapper.eval` of the controls of a frame |

## One copy of each package

The package imports the rocconstein `core`, `draw`, `input` and `phys-worker` packages. An app that imports one of them, or a package below them (`math`, `phys`, `phys-cpu`), must name it by the same path or URL as this package does. With two names the app has two copies of each type, and the compiler refuses the mix.

## Before rocconstein 0.1.0

The header names the rocconstein packages by relative path into `.tmp/rocconstein`, the checkout of `.rocconstein-version`. Get it before a check or a test:

```sh
scripts/fetch-rocconstein.sh
tools/roc/roc test packages/rocco/main.roc
```

In an app inside this repository, name the same paths, for example `draw: "../../.tmp/rocconstein/packages/draw/main.roc"`.

## Tests

The `ci.sh` step `rocco` runs the checks of this package and those of `tests/rocco`:

| Folder | Check |
| --- | --- |
| `encoder` | the draw words are the words of `core.Encoder` ("GPU words v1") |
| `particles` | the compute words of `gpu` in `core.Encoder` give on WebGPU the buffers of the CPU executor |
| `types` | the Boink values fit the `where` clauses of `gpu`, `input` and `phys-worker` |
| `rocks` | a game on this package in a browser (`tests/rocco/web.sh`, after `zig build host`) |

## Release

`scripts/release.sh` makes the bundle `rocco`: it turns the `core` path into the core URL of the release, and each `.tmp/rocconstein` path into the URL of that bundle in the rocconstein release that `ROCCONSTEIN_URLS` names (docs/RELEASING.md "rocconstein and roc-boink"). At the rocconstein 0.1.0 release, `.rocconstein-version` moves to its tag commit.
