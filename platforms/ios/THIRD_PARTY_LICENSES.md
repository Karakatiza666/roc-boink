# Third-party licenses

Boink's own code is under the [UPL 1.0](../../LICENSE), and [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) lists the rest.

The Swift core (`host/Core/`) copies no third-party source and links no third-party library. It uses the Swift standard library and Foundation of the toolchain or of the OS, and the Zig library of `hostlib/anim` (Boink's own code). The views (`host/Render/`), the replay app (`host/Replay/`) and the live app (`host/Live/`) use SwiftUI, UIKit and other system frameworks of iOS that are not distributed with the app. The live app also has `Pads.swift`, `Shared.swift` and `TextEngine.swift` of `platforms/macos/host`, Boink's own code. An app that uses files, sounds, saves, texts as pictures or the GPU of the core package is linked with `libboink_media.a`, or with `libboink_gpu.a` and `libwgpu_native.a`; `ios.sh link` puts their license texts into `licenses/` of the app. A third-party file that is added to `platforms/ios` later is listed here, with its license text.

| File | From | License |
|---|---|---|
| `host/Live/Http.swift` | `platforms/macos/host/Http.swift`, which is adapted from roc-native-macos 1b4142f6f5ceea9915662bfb3568bdb12b0230c9 `host/Http.swift` | UPL 1.0, the text in [LICENSE-UPL](LICENSE-UPL) |
