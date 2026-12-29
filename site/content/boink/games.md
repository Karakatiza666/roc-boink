---
description: "Make a game with rocconstein, a game engine of pure Roc packages, and the rocco package that connects it to Boink."
---

[rocconstein](https://github.com/Karakatiza666/rocconstein) is a game engine made of pure Roc packages: entity stores, a game loop with a fixed step, deterministic physics, GPU compute, drawing and input. Its packages import no platform. The package `rocco` connects them to Boink.

| Module | Gives |
|---|---|
| `RoccoFrame` | The frame spec of a game loop, the labels of a game and the output of a turn |
| `RoccoGpu` | The device and the surface, the GPU objects of 3D and 2D scenes, and resizing |
| `RoccoWorker` | The physics [service](/docs/boink/gpu) |
| `RoccoInput` | The actions of a game from the keys and the pointer of a frame |

## Name the packages

The header of `app.roc` names `rocco` and each rocconstein package that you import, by URL. `core` is the core of Boink, and `rb` is the core of rocconstein:

```roc
app [Model, main] {
	pf: platform "https://github.com/Karakatiza666/roc-boink/releases/download/<version>/roc-boink-web-<hash>.tar.zst",
	core: "https://github.com/Karakatiza666/roc-boink/releases/download/<version>/roc-boink-core-<hash>.tar.zst",
	html: "https://github.com/Karakatiza666/roc-boink/releases/download/<version>/roc-boink-html-<hash>.tar.zst",
	rocco: "https://github.com/Karakatiza666/roc-boink/releases/download/<version>/rocco-<hash>.tar.zst",
	rb: "https://github.com/Karakatiza666/rocconstein/releases/download/<version>/core-<hash>.tar.zst",
	draw: "https://github.com/Karakatiza666/rocconstein/releases/download/<version>/draw-<hash>.tar.zst",
	roc: "<the Roc nightly of the release>",
}
```

Each release of Boink lists the URLs in `urls.txt`, and the Roc nightly in `header.roc`.

> [!NOTE]
> All rocconstein URLs of an app must be from the one release that your `rocco` names. Roc treats two URLs of one package as two packages with two sets of types, and the compiler refuses the mix.

## The game loop

A game has a frame loop, `main.game`, next to its view. It reads the keyboard and the mouse from the controls of the frame, with no handlers, and draws into a GPU surface. It can post messages to a service without waiting. A game runs on the web, Blitz and DVUI. The hosts of macOS, Android and iOS cannot draw with `core.Render`, which `rocco` uses, and give a frame no keyboard or mouse. For what the GPU needs on each host, see [Workers and GPU](/docs/boink/gpu).

The [rocconstein README](https://github.com/Karakatiza666/rocconstein#readme) describes the packages and their examples.
