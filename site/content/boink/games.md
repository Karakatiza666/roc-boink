---
description: "rocconstein is a game engine of pure Roc packages that runs on Boink."
---

[rocconstein](https://github.com/Karakatiza666/rocconstein) is a game engine of pure Roc packages: entity stores, a game loop with a fixed step, deterministic physics, GPU compute, drawing, input and sound. It is a project of its own that builds on Boink. Its [README](https://github.com/Karakatiza666/rocconstein#readme) makes a first game and names the release of Boink that it fits.

A game has a frame loop, `main.game`, next to its view. It reads the keyboard, the pointer and the gamepads from the controls of the frame, with no handlers, and draws into a GPU surface. You can write such a loop with no engine too. For the GPU, the services and what each host needs, see [Workers and GPU](/docs/boink/gpu).
