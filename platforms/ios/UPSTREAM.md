# Upstream: iOS host

This target has no upstream import: no files were taken from any other project. The Swift core in `host/Core/` is written in this repository. It has no SwiftUI and no UIKit import, so it builds and tests on Linux (`zig build ios-core-test`).

| Item | Value |
|---|---|
| Repository | none |
| Licence | Boink's own code is UPL 1.0 (`../../LICENSE`) |
| Commit used | none |
| Linked | `libboink_anim.a` (`hostlib/anim`, the shared Zig parser), the Swift standard library of the toolchain |
| Check | `zig build ios-core-test` |
