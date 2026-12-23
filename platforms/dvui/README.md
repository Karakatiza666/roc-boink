# platforms/dvui: the DVUI desktop platform

> Supported target. DVUI is a full target, with routes, forms, keys, animation and dev mode. It runs on Linux, Windows and macOS. The differences from the other targets are in [the DVUI guide](../../docs/dvui/README.md#what-is-different-on-dvui).

The Roc side of the platform is in this folder (`main.roc`, `Task.roc`, `WebSocket.roc`, ...).
The Zig host is in `host/`. The guide is [docs/dvui/README.md](../../docs/dvui/README.md).
The build steps are the `dvui-*` steps of `build.zig` (`zig build -l`); the DVUI ones need `-Ddvui`.
