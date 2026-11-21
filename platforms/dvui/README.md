# platforms/dvui: the DVUI desktop platform (frozen)

> **Frozen.** As of 2026-11-21 this platform gets bug fixes only, no new features.
> It is superseded by the Blitz-based `desktop` platform, which is in development.
> It is kept as a working reference and fallback until the new platform reaches parity.
> What was left to do: [docs/gpu/DVUI-FROZEN.md](../../docs/gpu/DVUI-FROZEN.md).

The Roc side of the platform is in this folder (`main.roc`, `Task.roc`, `WebSocket.roc`, ...).
The Zig host is in `host/`. The guide is [docs/dvui/README.md](../../docs/dvui/README.md).
The build steps are the `dvui-*` steps of `build.zig` (`zig build -l`); the DVUI ones need `-Ddvui`.
