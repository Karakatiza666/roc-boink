# Third-party licenses

Boink's own code is under the [UPL 1.0](../../LICENSE), and [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) lists the rest.

The Swift core (`host/Core/`) copies no third-party source and links no third-party library. It uses the Swift standard library and Foundation of the toolchain or of the OS, and the Zig library of `hostlib/anim` (Boink's own code). SwiftUI, the animation API of the later replay app (row AN10), is a system framework of iOS and is not distributed with the app. A third-party file that is added to `platforms/ios` later is listed here, with its license text.
