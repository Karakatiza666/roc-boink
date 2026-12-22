# Mobile gaps against Skip: design (0.0.8)

Row SK0. Research only. This document lists what Skip gives to Android and iOS app developers that Boink does not give, and recommends the gaps to close in 0.0.8.

Sources:

| Side | Source |
|---|---|
| Skip | The public docs, read 2026-12-22. `skip.tools` now redirects to `skip.dev`. Links below are relative to `https://skip.dev/docs` (for example `/modules/skip-ui/`). Support levels (Full, High, Med, Low) are the levels of Skip's own tables. "src" marks an item that is not in Skip's table but is in the skip-ui source (presence only, not checked on a device) |
| Boink | `next-008` at 1de3a2c7: `packages/mobile/boink.zon`, `packages/mobile/Mobile.roc`, `platforms/android/`, `platforms/ios/host/`, `docs/GUIDE.md`, `docs/MOBILE_NAVIGATION_DESIGN.md`, `docs/MOBILE_DEV_DESIGN.md`, `CHANGELOG.md` (Unreleased), `experiments/skip-cross-compile/` |

Status words for Boink: "yes" (works on Android and is in the iOS element set of 0.0.8), "partial" (one OS, or a part of the feature), "no". The live iOS host with the full Android element set is work of 0.0.8 (MOBILE_DEV_DESIGN 3, decision Q3), so "yes" for iOS means "when that row lands".

## 1. Two models

| Part | Skip | Boink |
|---|---|---|
| Source language | Swift and SwiftUI | Roc with `.boink` templates |
| Android code | Lite: Swift transpiled to Kotlin. Fuse: Swift compiled natively, JNI bridge (`/modes/`) | Roc compiled to a native library; one Kotlin/Compose host draws the op list (`platforms/android/host`) |
| iOS code | Native SwiftUI | One Swift/SwiftUI host draws the same op list (`platforms/ios/host`) |
| Dev machine | macOS with Xcode for full apps; Linux only for libraries and CI (`/faq/`) | Linux for Android; a Mac (or a GitHub runner) for iOS |
| Size | Fuse adds about 60 MB to an Android app (`/modes/`) | One `libboink_app.so` with the app, the engine and JNI |
| Live edit | None documented: edit, build, run | `boink dev`: markup swap, rebuild with the model kept (`zig build dev-android`, MOBILE_DEV_DESIGN) |
| Escape hatch | `#if SKIP`, inline Kotlin, `ComposeView`, `UIViewRepresentable` (`/platformcustomization/`) | None for an app author: the element set is closed (`.closed = true` in `packages/mobile/boink.zon`) |
| Library ecosystem | Swift packages; wrappers for Firebase, Supabase, RevenueCat, Sentry, PostHog, Auth0 | Roc packages for logic; platform services only through the host |

Where Skip's approach does not fit Boink:

- Swift transpiling and Swift-on-Android bridging. Boink has its own language and one generic host per OS; it gets a feature by one element or one effect in each host, not by a port of an Apple API.
- Thin wrappers of large vendor SDKs (Firebase, Supabase, RevenueCat, Sentry). In Boink each one is host code in Kotlin and Swift plus a Roc API. Most of them (Supabase, PostHog, Sentry ingest) are HTTP APIs that `core.Http` already reaches; only the ones with a native SDK (FCM push, Play Billing, StoreKit) need host work.
- Inline native code in the app. Boink's closed element set gives one type-checked vocabulary for both OSes. The Boink form of an escape hatch is a host extension (an element or effect that a host project adds), which needs its own design (section 4, "later").

## 2. Gap table

Value: what an app author gains (high, med, low). Cost: work for Boink on both hosts (S: one row, M: one or two rows, L: a design and several rows).

### 2.1 UI components

| Feature | Skip has | Boink has | Value | Cost | Notes |
|---|---|---|---|---|---|
| Stacks, spacing, padding, alignment | VStack, HStack, ZStack, Spacer, frame (`/modules/skip-ui/`) | partial: `column`, `row`, `spacing`, `padding`, `align`, `width`/`height` (`boink.zon`); no overlay stack, no spacer | med | S | An `overlay` (ZStack, Box) and `spacer` are small |
| Scroll view | ScrollView (Full), ScrollViewReader (Med) | partial: only `list` scrolls (`Views.kt` 268); a `column` taller than the screen is cut | high | S | A `scroll` element (or a `scroll` flag on `column`) |
| Lists | List (High): sections, swipe to delete, drag reorder, row styles | partial: `list`, lazy `{#each ... lazy}`, `ctx.scroll_to!` (GUIDE "Lazy lists"); no sections, no swipe, no reorder | high | M | Sections are templates; swipe and reorder are host gestures |
| Grids | LazyVGrid/LazyHGrid (Med), Grid (src) | no | med | M | LazyVerticalGrid and LazyVGrid map well |
| Forms | Form (Full), Section (High), LabeledContent (src) | partial: `form` with submit (`boink.zon`); no grouped sections look | med | S | |
| Buttons | Button styles (Full) | yes: `button` with 5 `variant`s | - | - | |
| Text field | TextField (High), SecureField (Full), TextEditor (High), keyboardType, submitLabel, textContentType, @FocusState | partial: `text-field` single line, `placeholder`, `ctx.focus!`; no password, no keyboard kind, no multi-line, no autofill hint | high | M | `secure`, `keyboard`, `lines` attributes; autofill hints with them |
| Toggle (switch) | Toggle (High) | partial: `checkbox` only (`boink.zon`) | high | S | `switch` element, same events as `checkbox` |
| Slider | Slider (High) | no | high | S | `slider` with `value`, `min`, `max`, `step`, `bind:value` |
| Stepper | Stepper (High) | no | med | S | Compose has no stepper: two buttons in the host |
| Pickers | Picker: menu, segmented, navigation link (Med) | partial: `picker` drop-down menu only | med | S | `style={Segmented}` |
| Date and time picker | DatePicker compact (Med) | no | high | M | Material DatePickerDialog, SwiftUI DatePicker; the value is a date string |
| Color picker | ColorPicker (src) | no | low | M | |
| Menus | Menu (Full) | no | med | M | A `menu` of `button`s; also the overflow menu of a `bar` |
| Alerts and dialogs | alert, confirmationDialog (Full) | no: only the leave guard asks its question (GUIDE "Routing") | high | M | A `dialog` element shown while it is mounted |
| Toast, snackbar | none | no | med | S | Android Snackbar; iOS has none native (an overlay) |
| Popover | unavailable | no | low | - | |
| Sheets and covers | sheet, fullScreenCover, detents (one) | yes on Android, iOS with NV12: `screen = { present: Sheet }` (CHANGELOG Unreleased) | - | - | |
| Search | searchable (Med) | partial: `text-field` with `on_input_latest` (GUIDE "Tasks"); no search bar in the `bar` | med | M | |
| Pull to refresh | refreshable (Full) | no | high | M | `onrefresh` on `list` with a task; ends when the task ends |
| Swipe actions | swipeActions (src) | no | med | M | |
| Context menu | contextMenu (Low, src) | no | low | M | |
| Progress | ProgressView (High), Gauge (src) | yes: `progress` (GUIDE "Busy and progress") | - | - | |
| Maps | none in SkipUI; MapKit and GoogleMap by hand in `ComposeView` (`/app-development/`) | no | med | L | Needs a host extension or a Maps SDK dependency |
| Web view | SkipWeb: WebView, JS, cookies, policies (`/modules/skip-web/`) | partial: `Router.load!` opens http, https, mailto in the system browser (GUIDE "Routing") | med | M | An in-app browser tab (Custom Tabs, SFSafariViewController) is S; an embedded web view is L |
| Video and audio | SkipAV: AVPlayer, VideoPlayer, record (`/modules/skip-av/`) | no | med | L | ExoPlayer is a large dependency |
| Images from the app | asset catalogs, light and dark | yes on Android: `<image asset>` (CHANGELOG Unreleased); iOS `ios-symbol` | - | - | |
| Remote images | AsyncImage via Coil (Full) | no | high | M | `<image src="https://...">` with a cache; no new dependency needed |
| Symbols, icons | SF Symbols map to about 70 Material icons, or own SVG (`/modules/skip-ui/`) | partial: Material symbols in the host, a small SF-to-Material map (`Navigation.kt` 218) | med | S | A larger shared name table |
| Text styles | semantic fonts, Markdown in Text | partial: `text-style` (7 Material roles), `color` | med | S | Weight, italic, alignment, line limit |
| Custom fonts | Font files in `res/font` (Med) | no | med | M | Needs an asset path in `apk.sh` and `ios.sh` |
| Dark mode | colorScheme, preferredColorScheme (Full); Material 3 dynamic color | yes: system theme (`Theme.kt`), `<boink:media feature="prefers-color-scheme">`, `palette` | - | - | No app override of the scheme; no dynamic color choice |
| Dynamic type | env value (src) | partial: Compose `sp` follows the font scale; no API to read it | low | S | |
| Accessibility | label, value, hidden, heading, traits; reduce motion env | partial: `aria-label`, native roles, screen title, reduced motion for animations (GUIDE 1466, 637) | med | S | `heading` and `hidden` attributes |
| Haptics | UIFeedbackGenerator, SkipKit patterns (Full) | no | med | S | One effect, a few kinds |
| Gestures | tap, long press, drag, magnify, rotate (High) | partial: `click` on `button` only (`.events` in `boink.zon`) | med | M | `longpress` is S; drag and pinch need a gesture model |
| Drag and drop | draggable, dropDestination (src, partial) | no | low | L | |
| Animations | withAnimation, transitions, springs | yes: `in:`, `out:`, `transition:`, `animate:flip`, `pose`, `play:` (MOBILE_ANIMATION_DESIGN) | - | - | Boink is ahead: springs and keyframes on both hosts |
| Shapes, gradients, effects | Shapes, gradients, shadow, blur, mask (High) | no | med | M | Corner radius, background, border are the common part |
| Charts, Canvas | none | no | low | L | |

### 2.2 Navigation

| Feature | Skip has | Boink has | Value | Cost | Notes |
|---|---|---|---|---|---|
| Native stack, Back, predictive Back | NavigationStack (High) | yes on Android; iOS with NV12 (CHANGELOG Unreleased) | - | - | Boink keeps the URL of each screen |
| Tabs | TabView (High) | yes on Android; iOS with NV12 | - | - | |
| Split view (tablets) | NavigationSplitView (High) | no | med | L | |
| Toolbar, bar buttons | toolbar, bottom bar (Full) | partial: `bar` with title, `size`, `hidden`, `button` children; no bottom bar | low | S | |
| Custom URL scheme | onOpenURL plus a hand-written manifest filter (`/development-topics/`) | partial: Android `URL_SCHEME` (CHANGELOG Unreleased); iOS no | high | S | iOS: `CFBundleURLTypes` from `ios.sh link --url-scheme` |
| App Links, Universal Links | not documented | no | med | M | Needs a domain file from the author |
| State restoration | path bindings restored | yes: the stack, tabs and state come back after process death (CHANGELOG Unreleased) | - | - | |
| Open settings, tel:, sms: | openURL | partial: http, https, mailto only (`MainActivity.kt` 55) | low | S | |

### 2.3 State and persistence

| Feature | Skip has | Boink has | Value | Cost | Notes |
|---|---|---|---|---|---|
| Observable state | @Observable, @State, Combine (`/modules/skip-model/`) | yes: the model, `bind:`, shared state (GUIDE "Shared state") | - | - | |
| Key-value | UserDefaults, AppStorage | yes: `Stored.local`, `View.persist` (GUIDE "Storage") | - | - | |
| SQL | SkipSQL, SQLCipher, FTS (`/modules/skip-sql/`) | no | med | L | SQLite in the host or the engine; a typed Roc API is a design |
| Secure storage | SkipKeychain (`/modules/skip-keychain/`) | no | high | M | `Stored.secure` area: Keychain, Android Keystore |
| Files | FileManager, Bundle resources | partial: picked files on macOS only (`file_body`, GUIDE "HTTP") | med | M | |
| JSON, codecs | Codable | yes: `Codec.json`, `Codec.msgpack` | - | - | |
| Zip, XML | SkipZip, SkipXML | no | low | - | Roc packages, not host work |

### 2.4 Networking

| Feature | Skip has | Boink has | Value | Cost | Notes |
|---|---|---|---|---|---|
| HTTP | URLSession (`/modules/skip-foundation/`) | yes: `core.Http` on Android (GUIDE "HTTP"); iOS with the live host | - | - | |
| Streams, upload progress | URLSession bytes and upload | partial: `Http.open!` is "not on Android yet" (GUIDE "HTTP") | med | M | |
| WebSocket | URLSessionWebSocketTask | no on mobile: `pf.WebSocket` is web, Blitz and DVUI (GUIDE "Tasks") | med | M | Same API on the mobile platform |
| Cookies across starts | yes | partial: in memory per run (GUIDE "HTTP") | low | S | |
| Network status | SkipDevice, SkipKit | no | low | S | A `media`-like subscription |
| Background transfer | not documented | no | low | L | |

### 2.5 Device APIs

| Feature | Skip has | Boink has | Value | Cost | Notes |
|---|---|---|---|---|---|
| Camera, photo picker | SkipKit media picker (`/modules/skip-kit/`) | no | high | M | The system photo picker needs no permission on Android 13+ and iOS 14+ |
| Document picker | SkipKit | partial: macOS only | med | M | |
| Location | SkipDevice (`/modules/skip-device/`) | no | med | M | Permission flow first |
| Motion sensors | SkipDevice | no | low | M | |
| Bluetooth LE, NFC, QR | SkipBluetooth, SkipNFC, SkipQRCode | no | low | L | |
| Local notifications | UNUserNotificationCenter (Med) | no | med | M | Needs the permission flow |
| Push notifications | SkipNotify, SkipFirebaseMessaging (`/modules/skip-notify/`) | no | med | L | FCM and APNs need the author's accounts |
| Share sheet | ShareLink (Low) | no | high | S | `Intent.ACTION_SEND`, `UIActivityViewController` |
| Clipboard | UIPasteboard (Low) | no | med | S | |
| Biometrics | SkipKit BiometricAuthentication | no | med | M | |
| Permissions | SkipKit PermissionManager | no | med | M | Comes with the first API that needs one |
| Device and app info | AppInfo, DeviceInfo | no | low | S | |
| Contacts, calendar | SkipContacts, SkipCalendar | no | low | L | |

### 2.6 Platform integration

| Feature | Skip has | Boink has | Value | Cost | Notes |
|---|---|---|---|---|---|
| App id, name, version | one `Skip.env` for both builds (`/deployment/`) | no on Android: `applicationId = "dev.boink.host"`, label "Boink", version 1 "0.1" fixed (`platforms/android/host/app/build.gradle.kts` 16 to 20, `AndroidManifest.xml` 5); iOS: `--bundle-id` planned (MOBILE_DEV_DESIGN 7) | high | S | Without it no two Boink apps install side by side and no app goes to a store |
| App icon | `skip icon` from one SVG or PNG (`/skip-cli/`) | partial: replace resources in the host project by hand (GUIDE "Launch screen and icon") | high | M | An `ICON=` input to `apk.sh` and `ios.sh`; the resizes need a tool |
| Launch screen | not documented | yes: system splash, replaceable by hand (GUIDE "Launch screen and icon") | - | - | |
| Localization | `.xcstrings` converted for Android; no plurals (`/development-topics/`) | no, on any target | high | L | A cross-target design (strings, plurals, formats, RTL); not mobile only |
| Resources | per-module Resources | partial: `<image asset>` only | med | S | Fonts and data files with the same path |
| App lifecycle | scenePhase (Full) | partial: the host saves on `onStop` (`MainActivity.kt` 173); no event for the app | high | S | A subscription for active, inactive, background |
| Background tasks | foreground service (SkipDevice) | no | low | L | |
| Widgets, Live Activities | none on Android; hand-written | no | low | L | |
| In-app purchase | SkipMarketplace: StoreKit, Play Billing, review prompt (`/modules/skip-marketplace/`) | no | med | L | The review prompt alone is S |
| Analytics, crash reports | SkipFirebase, Sentry, PostHog | no | med | M | HTTP-based services work with `core.Http`; native crash capture is L |
| Auth providers | Auth0, Supabase, WebAuthenticationSession | no | med | M | `ASWebAuthenticationSession` and Custom Tabs for OAuth are M |
| Native code in an app | `#if SKIP`, Kotlin, ComposeView | no | med | L | Host extension design |

### 2.7 Tooling

| Feature | Skip has | Boink has | Value | Cost | Notes |
|---|---|---|---|---|---|
| Project init | `skip init`, `skip create` | yes: `boink new --platform=android`; iOS in 0.0.8 (MOBILE_DEV_DESIGN 7) | - | - | `boink new` prints `boink build` for Android (`zig/boink/src/new.zig` 176); it should print `boink dev` when MD rows land |
| Environment check | `skip doctor`, `skip checkup` | no | med | S | `boink doctor`: NDK, SDK, Java, adb, Xcode, simctl |
| Run on emulator and device | `skip app launch`, `skip android emulator` | yes on Android: `boink dev` (0.0.8); iOS simulator in 0.0.8 | - | - | |
| Hot reload | not documented | yes: `boink dev` levels 2 and 3 | - | - | Boink is ahead |
| Previews | Xcode Previews, iOS only | no | low | L | `boink dev` covers it |
| Release APK, AAB, IPA | `skip export`: APK, AAB, IPA (`/deployment/`) | partial: debug APK and unsigned release APK (`apk.sh` 6 to 10); no AAB; no IPA | high | S | Google Play takes only AAB |
| Signing | keystore.properties | partial: only the debug key (`BOINK_RELEASE_DEBUG_SIGN`) | high | S | `KEYSTORE`, `KEY_ALIAS`, passwords from the environment |
| Store upload | fastlane templates | no | med | M | Document `fastlane supply` and `pilot` first |
| CI templates | `skiptools/actions` | no for app authors | med | S | One workflow file from `boink new` |
| Testing | `skip test` parity, JUnit, Robolectric, device | partial: specs, `mobile-parity`, `android-device` groups for Boink itself; no spec run on a device for an app author | med | M | |
| Debugger | Android Studio on Kotlin | partial: logs (`Log.println` "Boink") | low | L | |

### 2.8 Counts of gaps (rows with "no" or "partial")

| Area | Rows | Gaps | High value gaps |
|---|---|---|---|
| UI components | 40 | 34 | 9 |
| Navigation | 8 | 5 | 1 |
| State and persistence | 7 | 4 | 1 |
| Networking | 6 | 5 | 0 |
| Device APIs | 13 | 13 | 2 |
| Platform integration | 12 | 11 | 4 |
| Tooling | 11 | 8 | 2 |
| Total | 97 | 80 | 19 |

Boink is ahead of Skip in: a Linux-only Android toolchain, `boink dev` with the model kept, size (no Swift runtime), springs and keyframes on both hosts, URL-keyed navigation that survives process death, and one checked vocabulary for both OSes.

## 3. Shortlist for 0.0.8

Rules for the shortlist: value high, cost S or M, and no dead end in the current design (an element or attribute of the closed vocabulary, or an effect through the existing host call). Each element row adds the element to both hosts, to `boink.zon`, `Mobile.roc`, `boink_mobile.h` and the wire lock (`tests/mobile/wire-v1.json`, refreshed in place: the version stays 1). Element rows go after the live iOS host row, so that they add to one iOS renderer.

| Row | What | Files | Steps | Size | Model |
|---|---|---|---|---|---|
| GP1 | App identity and store builds. `apk.sh` takes `APP_ID`, `APP_NAME`, `VERSION_CODE`, `VERSION_NAME`, `KEYSTORE` (+ alias and passwords from the environment) and has a `bundle` command for an AAB (`bundleRelease`). `ios.sh link` takes `--name` and `--version` beside `--bundle-id`, and `--url-scheme` (the iOS half of NV10). `boink dev` keeps `dev.boink.host` (decision Q5). GUIDE section "Publish a phone app" | `platforms/android/apk.sh`, `platforms/android/host/app/build.gradle.kts`, `AndroidManifest.xml`, `ios/ios.sh` (MI rows), `docs/GUIDE.md` | `android-check`, `apk.sh` build with each variable, `aapt2 dump badging` shows id, label and version; a mutant: the id is ignored | S | Sonnet |
| GP2 | `scroll`: a column that scrolls (Compose `verticalScroll`, SwiftUI `ScrollView`), with `ctx.scroll_to!` to an `id` | `packages/mobile/{boink.zon,Mobile.roc,boink_mobile.h}`, `tests/mobile/wire-v1.json`, `Views.kt`, iOS `Views.swift`, `examples/android/controls` | `boink-test`, `mobile-parity`, `android-linux-test` transcript (a scroll step), `ios-core-test` | S | Sonnet |
| GP3 | Controls: `switch` (as `checkbox`), `slider` (`value`, `min`, `max`, `step`, `bind:value` typed as a number), `text-field` gets `secure`, `keyboard={Text\|Number\|Decimal\|Email\|Phone\|Url}`, `lines` (multi-line) and `autofill={Username\|Password\|Email\|...}` | the files of GP2, `zig/boink` bind tables for `slider`, goldens | `boink-test`, `mobile-parity`, `android-linux-test`, `android-device` group `controls` (approved Pixel runs only), `ios-core-test`; mutants: `secure` not passed, `step` ignored | M | Sonnet |
| GP4 | `dialog`: an alert while it is mounted (`title`, a `text` child, `button` children); Back or a tap outside sends `close`; with `{#if}` it is plain state. Material `AlertDialog`, SwiftUI `.alert` | the files of GP2, `Navigation.kt` (Back order with screens and sheets), `tests/mobile/nav/stack.cases` | as GP3, plus the stack cases on both cores; mutant: Back closes the screen under the dialog | M | Opus (medium): the Back order with stack, sheets and guards |
| GP5 | Remote images: `<image src="https://...">` with `placeholder` (an asset name) and a memory and disk cache; the host loads with `HttpURLConnection` and `BitmapFactory` (no new dependency), iOS with `URLSession` | `boink.zon`, `Views.kt`, a new `Images.kt`, iOS `Views.swift`, GUIDE | `boink-test`, `android-linux-test` against a local server, `ios-core-test`; APK size recorded | M | Sonnet |
| GP6 | Phone effects in `Mobile`: `Mobile.share!(ctx, text)`, `Mobile.copy!(ctx, text)`, `Mobile.haptic!(ctx, Tap\|Success\|Warning\|Error)`, through the existing `onOpen` path of the host (`MainActivity.kt` 55) as new URL-like commands; and the subscription `<boink:media feature="app-state">` (`active`, `background`) | `packages/mobile/{Mobile.roc,boink.zon}`, `MainActivity.kt`, `Host.kt`, iOS host, GUIDE | `boink-test`, `android-linux-test` (the command is logged by the fake host), `ios-core-test` | S | Sonnet |

Order: GP1 and GP6 at any time; GP2, GP3, GP5 after the live iOS host row; GP4 after NV12 (the iOS stack), because its Back order joins the stack rules.

## 4. Later (0.0.9 and after)

| Gap | Why later |
|---|---|
| Localization | High value, but a cross-target design (web, Blitz, DVUI, macOS too): string tables, plurals, number and date formats, RTL |
| Secure storage (`Stored.secure`), SQL | Secure storage is M and fits `Stored`; SQL is a design for a typed Roc API. Neither is needed by an element row |
| Photo and document picker, camera | M; needs the file model of macOS (`file_body`) on mobile first |
| Date picker, pull to refresh, swipe actions, menus, search bar, grids, sections | M each; good next element rows once GP2 to GP4 set the pattern |
| App icon from one image | M; needs an image resize step in the release tools |
| WebSocket and `Http.open!` on mobile | M; the API exists, only the hosts lack it |
| Notifications (local, push), location, biometrics, permissions | M to L each; they need a permission flow design |
| Web view, maps, video, Lottie | L; better served by a host extension design than by core elements (`play:` keyframes cover simple Lottie uses) |
| In-app purchase, Firebase, analytics SDKs | L; vendor SDKs; HTTP-only services already work with `core.Http` |
| Host extensions (native code in an app) | L; the general answer for the long tail; needs a design that keeps the vocabulary typed |
| `boink doctor`, CI template, fastlane notes | S to M tooling; after GP1 makes store builds possible |
| Split view, widgets, background tasks, drag and drop, Bluetooth, NFC | Low value for 0.0.8 users |
