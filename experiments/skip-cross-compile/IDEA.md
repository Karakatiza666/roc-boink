No, the same is not true for Skip Fuse — you still need a Mac to build complete apps, even if you are only targeting Android first.
Unlike Lynx (which uses web technologies and standard Node/Android tooling), Skip is built around Swift and SwiftUI, which ties its app-building pipeline directly to Apple's developer tools.

Why Skip Fuse Requires macOS

• Xcode & SwiftUI Dependency: Skip operates as an Xcode build plugin (skipstone) and relies on the Apple SwiftUI and Xcode toolchains distributed exclusively with macOS to compile and translate your UI into Jetpack Compose.
• Limited Linux/Windows Support: While the skip CLI tool can be installed on Linux (and Windows via WSL) to create projects, manage the Swift Android SDK, or build standalone Swift frameworks/libraries, it cannot build complete apps outside of macOS.

Lynx vs. Skip Fuse (Android-First Without a Mac)


Requirement	Lynx	Skip Fuse
Primary Stack	Web (React/JS/CSS)	Swift & SwiftUI
Build Android on Windows/Linux?	Yes	No (complete apps require macOS)
Core Build Dependency	Node.js + Android SDK	macOS + Xcode + Android Studio

If you are developing on Windows or Linux and want to avoid buying a Mac right away, Lynx (or another non-SwiftUI framework) will let you build and ship for Android first. You can find more details on platform limitations in the Skip FAQ.
Are you looking for Swift-based cross-platform options that work on Windows/Linux, or trying to decide between Lynx and another framework for your Android-first build?

Can a custom compiler leverage Skip object files or link them to render native UIs for Android without MacOS / XCode requirement?

Technically yes, for custom or headless setups—especially now that Skip is open source—though out-of-the-box app building still expects Xcode.
Understanding how Skip Fuse actually compiles and links artifacts explains what a custom compiler or build pipeline can—and cannot—do without macOS.

How Skip Fuse Builds Native Android UIs

In Skip Fuse mode, the build pipeline relies on two distinct layers rather than simple object-file linking:
1. Compiled Swift Artifacts (.so / object files): Your Swift business logic and SkipFuseUI views are compiled natively for Android using the official Swift SDK for Android (which runs on Linux and Windows/WSL, not just macOS).
2. Transpiled Kotlin & Bridging Glue (skipstone + SkipUI): At runtime on Android, SkipFuseUI does not render pixels directly. Instead, every Swift view exposes a Java_view property over JNI (SkipBridge) that instantiates a Kotlin-side SkipUI object, which in turn renders native Jetpack Compose. Crucially, SkipUI itself is written in Swift and must be transpiled into Kotlin by the skipstone transpiler plugin.

What a Custom Compiler/Pipeline Would Have to Do Without macOS

Because Skip open-sourced its core engine (skipstone) and framework libraries (skip-fuse, skip-fuse-ui, skip-ui, skip-bridge), there is no proprietary black box stopping you on Linux or Windows. However, to bypass Xcode completely, your custom build system would need to replicate what the Xcode plugin orchestrates:
• Run skipstone Standalone: Invoke the open-source skipstone binary directly on Linux/Windows to transpile SkipUI (and any bridging headers) from Swift into Kotlin/Gradle sources.
• Compile Swift for Android: Use the open-source Swift Android SDK to compile your Swift code, SkipFuse, and SkipFuseUI into Android .so shared libraries.
• Assemble & Link in Gradle: Wire the generated Kotlin SkipUI sources, JNI bridge code, and compiled .so binaries into an Android Gradle project.

The Main Catch: Apple's SwiftUI Module

The reason Skip officially requires macOS for complete apps is that on iOS, import SwiftUI resolves to Apple's closed-source SwiftUI framework inside the Xcode SDK. If you write code on Linux/Windows without Xcode, you lack Apple's SwiftUI module definitions for local type-checking/IDE autocomplete unless you point your compiler directly against SkipFuseUI's public Swift interfaces (e.g., via module aliasing or custom SwiftPM targets).
You can inspect the exact bridging and transpilation mechanics in the SkipFuseUI documentation and the open-source Skip repository on GitHub.

I am exploring building a custom Swift-to-Android toolchain on Linux/Windows.

To build a custom Swift-to-Android toolchain on Linux or Windows without macOS, you can combine the official Swift SDK for Android with Skip’s open-source skipstone transpiler inside a custom Gradle or CMake build pipeline. Because all components of the Android compilation and UI bridging pipeline are open-source and natively support Linux (and Windows via WSL), you only need to replace the orchestration and type-checking duties that Xcode normally performs.

1. Core Toolchain Components

Your non-macOS build environment requires four open-source pieces:
1. Swift Toolchain & Swift SDK for Android: Install the matching host Swift toolchain (via swiftly) and the official Android SDK bundle from Swift.org alongside Android NDK r27d+. This compiles your Swift business logic and SkipFuseUI code directly into native ARM64 and x86_64 .so shared libraries.
2. skipstone CLI / Transpiler: Built from the skipstone/ package in the Skip GitHub repository (which already includes Linux release builds). You will invoke this directly to transpile SkipUI (and any Skip Lite modules) from Swift into Kotlin/Jetpack Compose and generate SkipBridge JNI glue code.
3. Skip Open-Source Core Packages: Pull skip-fuse, skip-fuse-ui, skip-ui, skip-model, and skip-bridge directly via SwiftPM.
4. Android Gradle + NDK Build System: Orchestrates swift build (or CMake), packages the resulting .so binaries and Swift runtime libraries (libc++_shared.so, libswiftCore.so, etc.) into jniLibs, and compiles the generated Jetpack Compose Kotlin code into an APK.

2. Solving the import SwiftUI Problem Without Xcode

On macOS, import SwiftUI resolves against Apple's proprietary SDK during iOS compilation, while Android targets compile against SkipFuseUI. Without Xcode on Linux/Windows, import SwiftUI will fail to resolve unless you handle module mapping in your custom build setup:
• Conditional Imports or Module Aliasing: Either guard imports in your shared source (#if os(Android) import SkipFuseUI #else import SwiftUI #endif) or pass -module-alias SwiftUI=SkipFuseUI in swiftSettings inside your Package.swift for Android targets.
• Custom SkipFuseUI Shim / Stubs for Linux Host Builds: If you want fast local syntax checking or unit testing on Linux without cross-compiling every time, point your host target to SkipFuseUI's public Swift interfaces, as they mirror Apple's SwiftUI API signatures.

3. Build Pipeline Architecture

Your custom build script or Gradle plugin should execute these steps in sequence:
1. Generate Bridge & Transpile UI (skipstone): Run the skipstone transpiler against your SwiftPM target and SkipUI dependencies. Output the generated Kotlin Compose files and SkipBridge JNI bindings into your Android Gradle module's build/generated/skip/ directory.
2. Cross-Compile Native Swift (.so): Invoke swift build --swift-sdk aarch64-unknown-linux-android28 (and x86_64 for emulators). This compiles your app logic, SkipFuse, SkipFuseUI, and the generated Swift-side JNI bridge wrappers into native shared libraries.
3. Bundle Runtime Dependencies: Copy your compiled .so files plus the Swift Android SDK's runtime .so libraries into app/src/main/jniLibs/<abi>/.
4. Assemble APK (./gradlew assembleDebug): Standard Android Gradle compiles the transpiled SkipUI Kotlin code, links against your jniLibs, and packages the final APK.

4. Key Caveats & Engineering Trade-offs

• No Visual SwiftUI Previews: Without Xcode, you lose live SwiftUI canvas previews; your UI feedback loop relies on deploying to an Android emulator or device.
• Parity Drift Risk: Because you are not compiling against Apple's actual SwiftUI module on Linux/Windows, it is possible to write a SkipFuseUI-supported signature that behaves slightly differently—or uses an API edge case—when you eventually compile on macOS for iOS. Running periodic CI checks on a macOS runner prevents drift.
• Pure Business Logic Alternative: If you don't strictly need SwiftUI syntax on Android, using the official Swift SDK for Android with swift-java and writing your Android UI directly in native Kotlin/Jetpack Compose eliminates skipstone and SkipUI transpilation entirely.
Which approach fits your setup best:
• Linux or Windows (WSL) as your primary dev OS
• Full SwiftUI-to-Compose via skipstone vs. native Kotlin UI + Swift core via swift-java
I can map out the exact Package.swift flags and Gradle/CLI commands for your target setup.