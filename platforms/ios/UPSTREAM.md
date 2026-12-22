# Upstream: iOS host

This target has no upstream import: no files were taken from any other project. The Roc files (`main.roc`, `Host.roc`, `Worker.roc`) are the Android platform's, from this repository. The Swift core in `host/Core/` is written in this repository. It has no SwiftUI and no UIKit import, so it builds and tests on Linux (`zig build ios-core-test`). The SwiftUI player and the replay app in `host/App/` are written here too; they build and run on macOS with Xcode (`scripts/ios.sh`, `.github/workflows/ios.yml`).

| Item | Value |
|---|---|
| Repository | none |
| Licence | Boink's own code is UPL 1.0 (`../../LICENSE`) |
| Commit used | none |
| Linked | `libboink_anim.a` (`hostlib/anim`, the shared Zig parser), the Swift standard library of the toolchain; in the app also SwiftUI and UIKit, system frameworks of iOS |
| Check | `zig build ios-core-test`; `scripts/ios.sh test oldest OUT` and `newest` in the simulator |
