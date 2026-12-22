# Upstream: iOS host

This target has one upstream file: `host/Live/Http.swift` is a copy of the macOS host's `Http.swift`, adapted from roc-native-macos (UPL 1.0, `LICENSE-UPL`, `THIRD_PARTY_LICENSES.md`). No other file was taken from another project. The Roc files (`main.roc`, `Host.roc`, `Worker.roc`) are the Android platform's, from this repository. The Swift core in `host/Core/` is written in this repository. It has no SwiftUI and no UIKit import, so it builds and tests on Linux (`zig build ios-core-test`). The SwiftUI views and player in `host/Render/`, the replay app in `host/Replay/` and the live app in `host/Live/` are written here too; they build and run on macOS with Xcode (`scripts/ios.sh`, `.github/workflows/ios.yml`).

| Item | Value |
|---|---|
| Repository | none |
| Licence | Boink's own code is UPL 1.0 (`../../LICENSE`) |
| Commit used | none |
| Linked | `libboink_anim.a` (`hostlib/anim`, the shared Zig parser), the Swift standard library of the toolchain; in the app also SwiftUI and UIKit, system frameworks of iOS |
| Check | `zig build ios-core-test`; `scripts/ios.sh test oldest OUT` and `newest` in the simulator |
