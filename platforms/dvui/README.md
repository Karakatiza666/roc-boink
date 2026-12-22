# platforms/dvui: the DVUI desktop platform

> Supported target. DVUI is a full target. 0.0.8 brings it to feature parity with the other targets, dev mode included (decision D8 of [../../docs/TEMPLATE_TARGETS.md](../../docs/TEMPLATE_TARGETS.md), plan: [../../docs/DVUI_PARITY_DESIGN.md](../../docs/DVUI_PARITY_DESIGN.md)). The freeze of 2026-11-21 is lifted; its record is [../../docs/gpu/DVUI-FROZEN.md](../../docs/gpu/DVUI-FROZEN.md).

The Roc side of the platform is in this folder (`main.roc`, `Task.roc`, `WebSocket.roc`, ...).
The Zig host is in `host/`. The guide is [docs/dvui/README.md](../../docs/dvui/README.md).
The build steps are the `dvui-*` steps of `build.zig` (`zig build -l`); the DVUI ones need `-Ddvui`.
