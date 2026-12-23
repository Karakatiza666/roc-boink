# Shared navigation for Android and iOS: design

> Note (0.0.8): `<script module>` in this document is `<script public>` now, and the names that boink reads (`init!` and others) can stand in `<script>`. See [SCRIPT_MODULE_DESIGN.md](SCRIPT_MODULE_DESIGN.md).

Status: design for row NV1 of 0.0.6, 2026-12-19, against 5f7f3623. NV2 (section 7.3), NV3 (section 8.4), NV4 and NV5 (section 8.5), NV6 (section 8.6), NV7 (section 8.7), NV8 (sections 4.6, 8.8), NV10 (section 6.1) and NV11 (section 8.9) are built; the rest is not. Section 1 is the state before NV3. Read first: `docs/GUIDE.md` "Routing", `docs/MOBILE_ANIMATION_DESIGN.md` 6.2.

Labels: [source] read in the named file. [measured] run in a probe for this design (section 7.1). [measured, NV2] run in Apple's simulator, iOS 18.5, 26.2 and 27.2, swipes from XCUITest (section 7.3). [docs] read in the linked vendor page on 2026-12-19. [reported] a developer forum, not the vendor's documentation. [inferred] reasoning, not checked. New words in examples are proposals; no example with a new word was compiled.

## 0. Answer

Can navigation be shared cleanly? Yes for routes, state, guards, the stack rules and the wire. No for the container code: each OS has one thin file on its own container. The limit is the list in the second table.

| Part | Shared | Where |
|---|---|---|
| Routes, `Route`, page state, guards, titles | yes | `routes/`, `core.Router` |
| The stack: what is on it, what a pop drops, what a guard holds | yes, one code | Generated Roc (the model) and `engine/nav.zig` (the history) |
| Wire: which screens exist, which one leaves | yes | Elements `<stack>`, `<screen>`, `<bar>`; the present op codes |
| Container, gesture, transition, bar look | no | Android: Navigation 3 `NavDisplay`. iOS: `UINavigationController` in a representable. The screens themselves stay SwiftUI views (`UIHostingController`); only the container is UIKit. About 200 to 300 lines each [estimate]; the iOS probe has 135 |

| Limit: what cannot be shared | What we do |
|---|---|
| The look and the physics of the transition and of the back gesture | Each OS keeps its own. Not a defect: it is what "native" means |
| An author's own push transition | Not offered. The native stack has only built-in ones (SwiftUI lists [`NavigationTransition`](https://developer.apple.com/documentation/swiftui/navigationtransition): `automatic`, `crossFade`, `zoom`; iOS 18) [docs]. Section 4.4 |
| A guard during a gesture | Android asks the question at the end of the gesture. iOS does not start the gesture; the Back button asks. If the guard turns on while the finger is down, iOS asks at the release and brings the screen back with its state [measured, NV2] |
| Back with no on-screen button (Android) | iOS has no system Back, so tabs and the root differ (section 6.4) |

### Dead-end risks

| # | Risk | What shows it early | Way out |
|---|---|---|---|
| D1 | Closed for iOS 18.5, 26.2 and 27.2 [measured, NV2]. SwiftUI cannot own this contract: a refused pop loses the view, and the hidden Back button does not stop the zoom gestures ([FB22226720](https://developer.apple.com/forums/thread/818848) [reported]). `UINavigationController` can: each gesture has a delegate or a closure that refuses. What stays open is iOS 17 and each new iOS version | `experiments/ios-nav-probe`: each UIKit answer must be "yes", each mutant must die. Run it for each new iOS version (workflow `ios-nav-probe`) | None needed now. The contract does not depend on the container. React Native Screens ships on UIKit too [source] |
| D2 | The stack exists three times: model, `nav.zig`, native container. They can disagree | A check after each turn in debug builds and in each test: live screens = history entries = container entries. A mutant must trip it | The tree is the truth for the container. The host never edits it |
| D3 | Shared words for bars, sheets and tabs grow until they are the smallest common part of both OSes | More than three attributes for one OS on `<bar>`, or a sample app that needs `per_os` for most screens | Stop adding words. An app for one OS is an app directory of its own (sections 4.2 and 4.5) |
| D4 | Covered screens stay mounted: memory, and hole calls on each write | Measured in NV7 (section 8.7): the calls of a write do not grow with the depth; a push and a pop grow by 11 calls a screen | Freeze covered blocks in the engine (not needed for the first version) |
| D5 | Navigation 3 changes fast: 1.0.1 to 1.3.0-alpha07 in this cache and on Google Maven; stable is 1.2.2 [docs: [releases](https://developer.android.com/jetpack/androidx/releases/navigation3)] | The same probe script on each update. 1.0.1 and 1.2.2 give the same event order [measured] | The public API we need is small. The same thing can be built on `SeekableTransitionState`; it saves 33 KB [measured] |
| D6 | The end of a gesture needs the new tree in the same main-thread turn. A pop 150 ms late moves the screen back, then out again [measured] | Any plan that moves engine turns off the main thread | Keep turns on the main thread, as now. This is a rule, not a wish |

I see no dead end. D1 was the one that could still hurt, and NV2 closed it with the UIKit file.

## 1. Today

| Fact | Evidence |
|---|---|
| A routed app compiles for `android` and runs on the recording sink: `Router.push!` and `go!` work | [measured] |
| It mounts one page. Back makes the page again: its state is lost (likes 1, next, back: likes 0), and the old page is removed at once | [measured] |
| The Android host does not handle Back. At any depth Back leaves the app | [source: `MainActivity.kt`] |
| The history lives in `platforms/macos/engine/nav.zig`, staged for Android too. The C entries `boink_engine_nav_go`, `_push`, `_state` exist; JNI has none of them | [source] |
| `Host.kt` reads asks of kind 6 only. Route changes (kinds 1 to 3), `load` (4) and `focus!` (5) are dropped | [source] |
| `<boink:leave>` is refused on mobile: "Mobile back has no leave guard yet" | [source: `packages/mobile/boink.zon`] |
| `nav.zig` ignores `proceed` and `stay`: macOS has no guards either | [source] |
| Web and Blitz hold a push, replace or pop in the host and send `held` | [source: `router.js`, `nav.rs`] |
| `<boink:title>` reaches the host as a SUB; nothing shows it | [source] |

## 2. Who owns what

### 2.1 The three choices

| Criterion | (a) The router owns the stack; the native container is driven and reports | (b) The native container owns it; the router follows | (c) Boink draws all screens and takes only the gesture |
|---|---|---|---|
| Native feel | Yes, the OS draws the transition and the bar | Yes | Copied by hand. Each OS version changes it (iOS 26 added a swipe from anywhere [reported]) |
| Interactive back | Native | Native | Android: possible with `PredictiveBackHandler` [docs]. iOS: own pan gesture and own physics |
| State of covered screens | The mirror keeps text, caret, `pose`. The container keeps the scroll | The same, but Roc can unmount a page that the container still shows | The host must keep all of it |
| Guard | Known before the gesture (2.2) | Too late: the container has popped | Full control |
| Deep link, restore | Set the list; the container follows | Two lists to set in the right order | Set the list |
| `left` of an exit | Navigation 3 tells the end: `onPop`, once for each popped screen [measured] | The container ends it without the engine | Own clock |
| Memory | Covered screens in the mirror; Android composes only what is seen [measured] | The same | The same, and all are composed unless we write that too |
| Tests | Stack rules on Linux; the container on an emulator | Only on devices | All on an emulator |
| Same view code, specs and web | Yes: `Nav` means the same on every host | No: the order of events depends on the OS | Yes |

Choice: (a). Both vendors support it. Android: "you own the back stack" ([Navigation 3](https://developer.android.com/guide/navigation/navigation-3/basics)) [docs]. iOS: the support is `setViewControllers(_:animated:)` and the delegates of `UINavigationController` ([docs](https://developer.apple.com/documentation/uikit/uinavigationcontroller)) [docs]; SwiftUI's `NavigationStack(path:)` can also be driven from outside, but it is not enough (section 3.3). (b) breaks the rule that the model is the truth. (c) is the maintenance dead end.

| Not used | Reason |
|---|---|
| Navigation 2 (`NavHost`) | It owns the stack |
| Skip's copy of `NavigationStack` on Compose | Same reason as for animation: the hosts are ours, and there is no Skip code in the tree |

### 2.2 The owner's rules

| # | Rule | Reason |
|---|---|---|
| O1 | The container shows the `<screen>` children of `<stack>` that do not leave, in order. Nothing else is its input | One truth (D2) |
| O2 | The host knows before a gesture if Back is free, held or at the root: `boink_engine_nav_back()` after each turn. No question to Roc during a gesture | Android needs the state ahead ([custom back](https://developer.android.com/guide/navigation/custom-back/predictive-back-gesture)) [docs]; iOS has no other way |
| O3 | Start, progress and cancel of a gesture do not reach Roc. Only a completed one does, as one `nav_go` | No model change that must be undone |
| O4 | The completed gesture runs its turn at once, in the same call | D6 |
| O5 | A gesture belongs to the screen that was on top when it started. If another screen is on top at the end, the host ignores the gesture | Without it a screen pushed during a gesture is popped in its place [measured] |
| O6 | A `<screen>` that leaves stays in the mirror until the container says that its transition ended. Then `left` | The exit rule of the engine |
| O7 | Events from a control in a covered or leaving screen are dropped by the host | A second tap in the 300 ms of a push |

### 2.3 One gesture, step by step

| Step | Android (`NavDisplay`) | iOS (`UINavigationController`) | Roc, engine |
|---|---|---|---|
| Start | Composes the covered screen again from the mirror [measured] | The covered view is still there [measured, NV2] | nothing |
| Move | Seeks the pop transition | Interactive pop | nothing |
| Cancel | Runs back; disposes the covered screen [measured] | Runs back. `nav_go` is not sent | nothing |
| Complete | `onBack` | The release report, `nav_go(-n)` | `nav_go(-n)`: event `pop`, the model drops n entries, LEAVE for each |
| End | `onPop(contentKey)` | Completion of the transition coordinator | `left(block)`, REMOVE |

## 3. What stays mounted

### 3.1 The smallest change

The generated router holds a list of entries in place of one page, for the mobile schema only. A keyed `{#each}` mounts them. The engine needs no change.

```roc
Entry : { id : U64, url : Str, route : Route, page : Page }
Model : { nav : Router.Nav, stack : List(Entry), made : U64, layouts : Layouts }
```

```html
<stack>
	{#each stack as e, i (e.id)}
		<screen data-boink-out="screen">
			{#if is_shown(e, layouts)}{#match e.page} ... {/match}{/if}
		</screen>
	{/each}
</stack>
```

Measured with a patched generator on the recording sink (root layout, three pages, bound page state, `ctx.at`, `{#await}`, a page guard; the patch is not in the tree):

| Case | Result |
|---|---|
| Push | Only CLONE records of the new screen. Covered screens get no record |
| Covered page | Keeps its state. Its task writes into the right entry while it is covered. Its `{#await}` settles |
| Pop | One LEAVE. Its title SUB goes at once. `left` gives REMOVE |
| Pop of two | Two LEAVE records in one batch |
| Title | The last mounted title is the one of the top screen |

| Part | Change | Size [estimate] |
|---|---|---|
| Route scan (`routes.zig`) | A second form of `Routes.boink`, chosen by a field `.stack` of the schema. `route` and `nav` of a page are those of its own entry: a covered page must not see the URL of the top one, or its `{#await}` restarts | 150 lines, goldens |
| Generated Roc | `next`: Push adds an entry with a new `id`; Pop cuts the list; Replace keeps the entry when the route is equal, else gives a new `id`. The guard effect reads the top entry | in the row above |
| `core.Router` | None for the stack. Later `Router.reset!` (6.2) | 0 |
| Engine (`hostlib/engine`) | None. It gives a LEAVE for any static `data-boink-out`, it does not read the text [source: `compile.zig` `animBits`] | 0 |
| `nav.zig` | Mobile mode: a pop drops the entries after it (there is no Forward); guards, `proceed`, `stay`; a push of the URL that is already on top is dropped | 150 lines |
| Adapter | Which screen a guard is in: walk from its block to the block of its `<screen>` | 40 lines |
| Web, Blitz, macOS | Same generated text, same bytes. `nav.zig` is in macOS too: the mobile mode is off there. Later, macOS can use the guard code for `<boink:leave>` | 0 for web and Blitz |

### 3.2 What changes for the author on mobile

| Topic | Web | Mobile |
|---|---|---|
| Back to a page | The page is made again by `init` | The page is still there |
| Root layout | Mounted once, around the page | Mounted once, around the container. Keep it thin: a palette, not a header |
| Layouts below the root | Mounted once while the URL is in them | In each screen. Their state is still one record, shared; their `{#await}` runs once for each screen |
| `<boink:every>`, tasks of a covered page | gone | still run |

### 3.3 The containers

| Job | Android, `Navigation.kt` | iOS, `Navigation.swift` |
|---|---|---|
| Stack | `NavDisplay(backStack, onBack, entryDecorators, entryProvider)`; the key is the node key of the screen | `UINavigationController` in a `UIViewControllerRepresentable`, one `UIHostingController` for each `<screen>`, key is the node key. `setViewControllers(_:animated:)` makes the container equal to the mirror |
| Covered scroll | `rememberSaveableStateHolderNavEntryDecorator`: the first row in view is kept, plain `remember` is lost [measured] | The covered view lives: scroll, `@State`; focus comes back after the pop [measured, NV2] |
| Free or held | Innermost `BackHandler(enabled = held)`: the container shows no preview [measured] | Three places refuse: the delegate of `interactivePopGestureRecognizer` and of `interactiveContentPopGestureRecognizer` (iOS 26), `navigationBar(_:shouldPop:)` for the Back button, an override of `popToViewController` for its long-press menu. Zoom, if it comes: `ZoomOptions.interactiveDismissShouldBegin` (iOS 18) [measured, NV2] |
| No transition (replace, reduced motion) | `transitionSpec` in the entry metadata | `setViewControllers(_:animated: false)`. The flag can come from a `Transaction` with `disablesAnimations` [measured, NV2] |
| Size | Navigation 3 adds 82 KB to a release APK; our own transition code would add 49 KB [measured, small test app] | none |
| End of a transition, `left` | `onPop` | Completion of the transition coordinator, then one `left` for each controller that is not in the mirror, also for the middle screens of a pop of several [measured, NV2]. `onDisappear` is not used: it comes for covered screens too, and not for middle ones |

The screens themselves stay SwiftUI views: each `<screen>` is drawn by SwiftUI inside its `UIHostingController`, and the bar buttons and titles come from the same tree. Only the container, its gestures and its transition are UIKit.

Why not `NavigationStack(path:)` [measured, NV2]: the plain case is right on all three runtimes (setter once at the release, hidden Back button stops the edge and the content swipe, no animation on request). These are wrong. (1) When the setter changes nothing, the container stays one screen short; when SwiftUI is made to read the path again, it builds a new view and the state is lost. (2) With the zoom transition the hidden Back button does not stop the swipes. (3) On 18.5 a push or a replace during a swipe leaves container and path different. (4) The setter does not say which screen the gesture belonged to, so O5 needs UIKit anyway.

Rules for `Navigation.swift`, each from a failure or a need seen in the probe:

| Rule | Reason |
|---|---|
| Send `nav_go` at the release, from `notifyWhenInteractionChanges`, not cancelled, and only for the `willShow` whose coordinator is interactive | On a cancel UIKit calls `willShow` again for the screen that stays; it is then not interactive. The first probe took it for a pop, and each cancelled swipe popped |
| No change of the container during a transition. Compare with the mirror at its end | This alone gives the right result for push, pop and replace during a swipe, for a refused pop and for a late guard |
| The Back button and the menu never pop by themselves: the override sends `nav_go` and returns "no" | The container is only driven (O1) |
| The escape gesture of VoiceOver must take the same way (`accessibilityPerformEscape`) | [inferred], not tested |

Warning from others: React Native Screens owns its stack outside the main thread and has code for screens that iOS removed before the owner knew ([RNSScreenStack.mm](https://github.com/software-mansion/react-native-screens/blob/0afde8df193168306078a3b186f9feb18cfb3476/ios/legacy/RNSScreenStack.mm), lines 875 to 900) [source]. O4 takes that class of defect away.

## 4. What the author writes

### 4.1 New words

| Word | Where | Meaning | When |
|---|---|---|---|
| (none) | `routes/` on a mobile target | The pages are a native stack. No declaration | NV4 |
| `<bar>` | anywhere in a page | The bar of this screen: its `<button>` children are the bar buttons; `size={Large}`, `hidden` | NV4 |
| `<boink:title>` | as today | The title in the bar of its own screen | NV4 |
| `<boink:leave>` | as today | 6.3 | NV3 |
| `screen : Mobile.Screen` | `<script module>` of a page, beside `init` and `guard` | `present`: `Push` (default), `Sheet`, `HalfSheet`, `Cover` (section 4.6); `transition`: `Native` (default), `None` | NV8 (`present`); `transition` later |
| `tabs : List(Mobile.Tab(Route))` | `<script module>` of the root layout | Native tabs, each with its own stack | NV11 (Android; iOS is NV12) |

`<stack>`, `<screen>` and `<tabs>` are made by the route scan. An author who writes a router by hand uses them too.

### 4.2 One app on the web and on both mobile OSes

Web and Blitz (HTML elements), mobile, DVUI and macOS each have their own elements, so one `Page.boink` cannot serve two element sets. No file name has a target suffix. An app that runs on several element sets has one app directory for each, and the directories import the same Roc modules (logic) from a shared package. boink makes `Route` from the `routes/` of each directory, so the same directory names give the same `Route` and URLs.

```
shared/
  main.roc                 package [Posts] {}
  Posts.roc                Roc logic, shared by all
web/                       web and Blitz
  app.roc
  routes/
    Layout.boink
    Page.boink             /
    posts/[id=U64]/
      Page.boink           /posts/7
mobile/                    Android and iOS
  app.roc
  routes/
    Layout.boink
    Page.boink             /          (a tab)
    posts/[id=U64]/
      Page.boink           /posts/7   (pushed)
    compose/
      Page.boink           /compose   (a sheet)
    profile/
      Page.boink           /profile   (a tab)
```

```html
<!-- mobile/routes/posts/[id=U64]/Page.boink: the same for Android and iOS -->
<script lang="roc">
import core.Router
import shared.Posts
import Route
Model : { likes : U64 }
</script>
<script module lang="roc">
init : { id : U64 } -> Model
init = |_| { likes: 0 }
</script>

<column spacing={12} padding={All(16)}>
	<boink:title>Post {params.id}</boink:title>
	<bar>
		<button onclick={|_| likes = likes + 1}>Like</button>
	</bar>
	{#await |io| Posts.load!(params.id, io)}
		<text>Loading</text>
	{:then p}
		<text in:fade={{ duration: 150 }}>{p.body}</text>
	{:catch e}
		<text>{Posts.message(e)}</text>
	{/await}
	<button onclick={|_, ctx| Router.push!(ctx, Route.href(PostsId({ id: params.id + 1 })))}>Next</button>
</column>
```

```html
<!-- mobile/routes/Layout.boink -->
<script module lang="roc">
tabs : List(Mobile.Tab(Route))
tabs = [
	{ route: Index, title: "Home", icon: "house" },
	{ route: Profile, title: "Profile", icon: "person" },
]
</script>
{@render children()}
```

```html
<!-- mobile/routes/compose/Page.boink -->
<script module lang="roc">
screen : Mobile.Screen
screen = { present: Sheet }
</script>
<form onsubmit={|_, ctx| Router.go!(ctx, -1)}>
	<boink:title>New post</boink:title>
	<boink:leave when={draft != ""} />
	<text-field bind:value={draft} />
	<button submit>Send</button>
	{#if nav.held != None}
		<text>Discard the draft?</text>
		<button onclick={|_, ctx| Router.proceed!(ctx, nav)}>Discard</button>
		<button onclick={|_, ctx| Router.stay!(ctx, nav)}>Keep</button>
	{/if}
</form>
```

### 4.3 Modals and tabs

| Topic | Rule |
|---|---|
| Sheet, cover | An entry of the stack with a URL. Back, a drag down and `Router.go!(-1)` are the same pop. Entries pushed while it is open go into the sheet's own stack: the host cuts the flat list at each modal entry |
| Native parts | Android: an overlay scene of Navigation 3 with `ModalBottomSheet`; iOS: [`sheet(item:)`](https://developer.apple.com/documentation/swiftui/view/sheet(item:ondismiss:content:)), and [`interactiveDismissDisabled`](https://developer.apple.com/documentation/swiftui/view/interactivedismissdisabled(_:)) for a guard, which is documented [docs] |
| Dialog | Not a route. It is state of a page (`{#if}`). A native `<dialog>` element is a row of its own |
| Tabs | `nav.zig` keeps one list for each tab. A tab mounts at its first selection and then stays. `Nav` is the one of the active tab |
| A push of a route that another tab owns | Selects that tab and pushes there. A URL belongs to the tab whose root path is the longest prefix of its path at a `/`; `/` owns only itself; a URL that no tab owns stays in the active tab |
| Web | `tabs` does not exist there: the web layout draws its own links |
| Dependency | Tab icons need the `image` element (V2 of the vocabulary) |

### 4.4 With `in:` and `out:`

| Case | Rule |
|---|---|
| Push and pop | The container plays. `in:` and `out:` inside the page do not play: they are local to their own block, as today |
| `in:...\|global` in a page | Plays with the push, inside the moving screen |
| A page element that comes later (`{#if}`, `{:then}`) | Plays as always |
| A covered screen shown again | No `in:` plays again. It was not mounted again |
| An author's own transition between two views | Not a route change: a `{#match}` in one page with `in:` and `out:` |
| `out:` at the root of a page | Does not replace the pop. Boink warns |

### 4.5 For one OS

| Offer | Android | iOS | In a shared view |
|---|---|---|---|
| `<bar size={Large}>` | `LargeTopAppBar` | [`toolbarTitleDisplayMode`](https://developer.apple.com/documentation/swiftui/view/toolbartitledisplaymode(_:)), iOS 17 [docs] | shared word, own look |
| Back button | Arrow, no text | Chevron, with the long-press menu | none needed |
| Swipe from any place in the content | no | iOS 26 [reported] | none needed |
| Zoom transition | later, shared elements | iOS 18; possible under a guard, only in the UIKit form (`interactiveDismissShouldBegin`) [measured, NV2] | later: `transition: Zoom("id")`; iOS 17 and Android use `Native` |
| `compose-bar-scroll={...}` | collapse while scrolling | refused: "the iOS bar collapses itself" | extension attribute, later |
| A screen of its own | an app directory for Android | an app directory for iOS | the way out for all else (section 4.2) |

Tablets (list and detail side by side): later. Both OSes can do it from the same flat list (Navigation 3 scenes, [`NavigationSplitView`](https://developer.apple.com/documentation/swiftui/navigationsplitview) [docs]), but a split shows two screens as "current". That changes `nav`, the title, the focus and O7, and no device or test here covers it. The flat list does not block it.

### 4.6 Sheets and covers (NV8)

Section 4.3 gives the model: a sheet or a cover is an entry of the stack with a URL. This section fixes what the author writes and what each OS does.

| Point | Choice | Reason |
|---|---|---|
| Where | `screen : Mobile.Screen` in the `<script module>` of the page, beside `init` and `guard`: `screen = { present: Sheet }` | One place for each route, as `guard`. The route scan reads the name, as it reads `guard`. A page with no `screen` is a push |
| Type | `Mobile.Screen : { present : Mobile.Present }`, `Mobile.Present : [Push, Sheet, HalfSheet, Cover]` | A record, so `transition` can come later in the same value |
| Detents | `Sheet` opens at the full height. `HalfSheet` opens at half the height; the user can drag it to the full height | The two detents that both OSes have: Android `ModalBottomSheet` (partly or fully expanded), iOS `presentationDetents([.medium, .large])` and `[.large]` [docs]. More detents are more words (D3) |
| Cover | The full window, from the bottom. No drag closes it | iOS `fullScreenCover` has no dismiss gesture [docs]. Android shows it in the window, over the stack, with a slide from the bottom |
| Close | Back (key, gesture), a drag down or a tap on the scrim (sheets only), the close button of the bar, `Router.go!(ctx, -1)`. All are one pop: `nav_go(-n)` | Section 4.3: the router owns the stack (O1 to O4). The drag down of a sheet that holds n screens is `nav_go(-n)`: the whole sheet goes |
| Bar | The first screen of a sheet or a cover has a close button (an X) in place of the Back arrow. A cover always has its bar; `<bar hidden>` removes it. A sheet has a bar only with a title or bar buttons, as the first screen of the stack | Material and iOS show a close action on a modal. A cover with no bar has no way out on iOS |
| Guard | `<boink:leave>` in a sheet or a cover holds its close as it holds a pop (6.3). The sheet does not go; it moves back to its place, and the page asks. On iOS: `interactiveDismissDisabled` while `nav_back` is 2 | The rule of a pop. The host asks before the sheet animates away (M2) |
| Screens pushed in a sheet | They are in the sheet, with the push transition (section 4.3: the host cuts the list at each modal entry) | Both OSes: a stack inside the sheet |
| The first entry | Its `present` is ignored: it is the bottom of the stack | Nothing is under it to cover. A deep link to a sheet route shows a plain screen |
| Web, Blitz, DVUI, macOS | No change. `screen` is a value of a mobile page; the route scan reads it only for the stack form | `Mobile` is not in the web packages; an app for both has one app directory for each element set (section 4.2) |

```html
<!-- mobile/routes/compose/Page.boink -->
<script module lang="roc">
import mobile.Mobile
screen : Mobile.Screen
screen = { present: HalfSheet }
</script>
```

The route scan makes `present_of : Route -> Mobile.Present` and puts `present={present_of(e.route)}` on each `<screen>`. With no page that declares `screen`, it makes neither, and the generated text is the same as before.

Host rules, after O1 to O7:

| # | Rule | Reason |
|---|---|---|
| M1 | The live screens are cut into groups before each screen whose `present` is not `push`, except the first screen. Group 0 is the stack; each next group is one sheet or cover, with its own stack | Section 4.3 |
| M2 | A close of a modal (drag, scrim, the close of the host) sends `nav_go(-n)`, n = the live screens from the modal screen to the top, in the same call (O4). The host then reads the live screens: when the modal screen is not live, the close goes on; else a guard held it and the modal stays | The router owns the stack. No modal state in the host that must be undone |
| M3 | A close belongs to its modal screen (O5): when the screen is no longer live, the close sends nothing | A pop during a drag |
| M4 | A modal screen that leaves stays shown until its hide transition ends; then `ended` for it and for each screen of its group (O6) | One `left` for each screen, also for the screens pushed in the sheet |
| M5 | `present` of a screen is read at its mount; a later change does nothing | An entry keeps its route; only a replace with another route makes a new screen |

## 5. Layers

```
routes/ -> Routes.boink (Model.stack)            Roc: what is open, page state, guards of routes
     |  commands                ^ events
     v                          |
engine/nav.zig                  |                Zig: history, index, holds (one code, both OSes)
     |  <stack><screen/>...     | nav_go, nav_push
     v                          |
mirror (Kotlin, Swift)  ------- +                live screens = history entries
     v                          ^
NavDisplay | UINavigationController -+   native: gesture, transition, bar
```

## 6. The contract

### 6.1 Port `boink.nav`

| Text | Mobile |
|---|---|
| `start\nBASE\nTRANSITIONS\nURLS` | ignored, as on Blitz |
| `push`, `replace`, `go\nN`, `proceed`, `stay`, `load` | as today. `go` with N above 0 does nothing. `load` opens the system browser |
| Events `push`, `replace`, `pop`, `held`, `stay` | as today, same texts |
| `reset\nURL0\nURL1...` (NV10) | Sets the whole stack: deep link, log-out. The entries at the start with the same URL stay. No event of its own: the host answers with `pop`, `replace` and `push` up to the last URL, so no app has a new case to match. A held reset is `held` with the kind `pop` or `replace`. Web: a `replace` with the last URL |
| event `link\nURL` (NV10) | The system opened the app with a link. `Router.link` reads it; the generated router of a stack answers with `reset`: the pages above the link's page in `routes/`, then its URL |
| `tabs\nROOT0\nROOT1...` (NV11) | The root URL of each tab, sent by `init!` of the generated router. The host keeps one history for each tab |
| event `tab\nK\nINDEX\nURL` (NV11) | Tab K is active, at entry INDEX with that URL |

### 6.2 C entries and wire

| Addition | For | When |
|---|---|---|
| `uint32_t boink_engine_nav_back(void)`: 0 root, 1 free, 2 held. Read only | O2 | NV3 |
| JNI: `nav_go`, `nav_push`, `nav_back` (`nav_state` and `nav_url` are not needed: the URLs come in the text of the asks 1 to 3, see 8.4) | Android | NV3 |
| Tags `stack`, `screen`, `bar`; attributes `size`, `hidden` | section 4 | NV4 |
| `data-boink-out="screen"`: the exit that the container ends | O6 | word reserved now (section 8.1) |
| `present` on `screen` (`PRESENT`: `push`, `sheet`, `half-sheet`, `cover`) | sheets and covers (4.6) | NV8 |
| Tags `tabs`, `tab` (`title`), flag attribute `selected`; `boink_engine_nav_tab(k)`: 1 when the active tab changed; ask kind 7 (`from`, `to`: the tabs; text `K\nURL`, see 8.9) | tabs | NV11 |
| `transition` on `screen` (`boink_engine_nav_link` came with NV10) | transitions | later |

No new op code, no new field in a record. The wire version stays 1; the lock is refreshed in place. `boink_engine.h` grows, so macOS compiles the new declarations.

### 6.3 What a guard holds on a stack

A guard protects a draft. On a stack a push does not destroy the page below, so it is not held.

| Move | Held by `<boink:leave>` when |
|---|---|
| Push | never by a guard in a screen |
| Pop | a dropped screen has a guard |
| Pop of several | the stack goes back to the topmost guarded screen first, then the rest is held. The user sees the question on the screen that asks it |
| Replace, same path | `holds` is `Query` or `Fragment` and that part changes |
| Replace, other path; `reset` | a dropped screen has a guard |
| Any | a guard in the root layout holds as on the web |
| App closed by the user or the OS | never: neither OS lets an app refuse. Use `<boink:persist>` for the draft |

### 6.4 Semantics

| Case | Android | iOS |
|---|---|---|
| System Back at the root | The container is off; the OS shows its home preview and leaves. The process lives [measured] | no such event |
| Back at the root of a tab that is not the first | Selects the first tab ([fixed start destination](https://developer.android.com/guide/navigation/principles) [docs]) | no such event |
| Cancelled gesture | O3. No Roc call | same |
| Pop of several (`go!(-3)`, the long press of the iOS Back button) | One transition from the top to the target. `left` for each; a screen that was never shown ends at once [measured] | One `setViewControllers` call. The long-press menu stops at a guarded screen (6.3) |
| Push during a pop | Allowed. The transition turns to the new screen [measured] | Allowed [measured, NV2] |
| Push or pop by Roc during a gesture | The container follows the tree; the end of the gesture does nothing (O5) | same |
| Double tap on a button that pushes | The second tap is dropped (O7). A task that pushes the URL on top is dropped in `nav.zig` | same |
| A guard turns on during a gesture | The completed gesture gives `held`. The screen runs back by itself [measured] | The same end: the tree did not change. The screen runs back by itself [measured, NV2] |
| Replace | No transition | same |
| Link from outside, app not running | One entry: the link. Later with `reset`: the pages above it in `routes/` first | same |
| Link while the app runs | Modal entries close first (a guard there holds), then a push. Later with `reset`: the new stack replaces the old one, as the Android principles say [docs] | same |
| Rotation | The session and the mirror live on; the container is built again; the scroll comes from the saved state; a running gesture counts as cancelled | no rebuild |
| Background | Leaving screens end now: `left` for each. A late report of the container finds no token | same |
| Process death | The host saves the URLs of the stack (`onSaveInstanceState`) and, at the next start, pushes them before the first frame. Page state is made by `init`; what must live is `<boink:persist>` | the same, with scene storage |
| Keyboard, focus | A push, or the start of a gesture, takes the focus and closes the keyboard. Back does not open it again; text and caret are kept. The host asks for no focus in a screen that is only a preview | same |
| Accessibility | The covered screen is not in the tree. The host gives the new screen a pane title from `<boink:title>` | The OS moves the focus [inferred] |
| Reduced motion | Duration scale 0: Compose ends at once. No code | The OS still reports a transition of 350 ms; `left` comes at its end |
| Reserve | No report of the end after 1 s more than the transition: `left`, one log line | same |

## 7. Tests

### 7.1 Probes run for this design

| Probe | Where | Answer |
|---|---|---|
| Routed app for `android`, as it is | Linux sink | Works; one page mounted; state lost on Back |
| Stack as a keyed each, hand-written and from a patched generator | Linux sink | Section 3.1. No engine change |
| `NavDisplay` 1.0.1 and 1.2.2 with an outside owner; gestures from `DirectNavigationEventInput` | emulator, Android 16 | Pop in the same call: no jump, then one `onPop`. Refused pop: runs back, stays correct. Pop after 150 ms: jumps |
| Guard as an inner `BackHandler`; push and pop during a gesture; pop of two; push during a pop (these only with 1.0.1) | the same | Sections 2.2, 3.3, 6.4 |
| Real edge swipe with `input motionevent`: hold and cancel, complete, at the root (1.0.1) | the same | Same order of events; at the root the launcher comes up |
| APK size with R8 | Gradle | 1 992 672 B without; 2 041 824 B own transition; 2 074 989 B Navigation 3 |

The phone was not used. The probes stay in `.tmp/nav` of the worktree.

### 7.2 What can be tested without an iPhone

| Layer | Test | Runs on | Mutants that it must kill |
|---|---|---|---|
| Stack rules, guards, `nav_back` | Unit tests of `nav.zig` with a table of cases, one for each row of 6.3 | Linux | a push is held; a multi-pop skips the guard; a pop keeps the entries after it; a double push is kept |
| Generated Roc | Goldens, `TestHost` expects | Linux | a covered page reads the URL of the top; a replace keeps the `id`; the guard effect reads the first entry |
| Op stream | Recording `stack` in `tests/mobile/parity`, for `android` and `ios` | Linux | no LEAVE at a pop |
| Host rules O1, O5, O6, O7 | Scripted cases with a fake container, one file that both hosts read | JVM; Swift on Linux | a gesture pops another screen; `left` before the end; two `left`; a tap in a covered screen is sent |
| Agreement (D2) | Screens = entries after each turn | all of them | the host edits its own list |
| Container, Android | Emulator: swipe, cancel, guard, scroll after Back, rotation in a transition, `kill` in the background and restart | emulator | pop in a later turn; no state holder; the innermost handler is missing |
| Container, iOS | The NV2 probe, run for each new iOS version; later the replay app | simulator on a GitHub runner | - |
| Not covered | Feel, VoiceOver and TalkBack speech, tablets | - | - |

### 7.3 The iOS probe (NV2)

NV2 is done. Decision: the UIKit file. The probe is `experiments/ios-nav-probe/` (README: the answers and the mutants) and runs from the workflow `ios-nav-probe` on a GitHub runner, images `macos-15` (18.5, 26.2) and `xcode-27` (27.2). A real swipe needs XCUITest, so the probe is a small Xcode project with a UI test target. iOS 17 is the minimum and is on no image (section 10).

| # | Question | SwiftUI | UIKit |
|---|---|---|---|
| P1 | Setter only at the end of a completed swipe | yes; not if the path changes during the swipe | yes |
| P2 | Refused pop: does the view come back | no; with a forced update a new view without its state | yes, the same view |
| P3 | Does the guard stop edge and content swipe | yes; no with zoom | yes, also with zoom |
| P4 | End reported once, after the transition | yes for the top screen; nothing for the middle ones | yes, `left` for each |
| P5 | Scroll, focus, `@State` of the covered view | live | live |
| P6 | Path change during a swipe, push during a pop | 18.5: container and path differ | right: waits for the end |
| P7 | Path change without animation | yes | yes |

The long-press menu pops several screens in one call and stops at a guarded screen (6.3) in the UIKit form. The probe stays as the test for each new iOS version.

## 8. Plan

### 8.1 What the running rows must respect now

| Row | Respect | Why | Cost now |
|---|---|---|---|
| AN5 (Kotlin core) | 1. The wait list of an exit takes an item that is not a play: "ended from outside". 2. The word `screen` as the whole `data-boink-out` text is reserved: it never goes to the parser and is not "unknown". Until a container exists, the exit ends at once, with no log line. 3. "Background" and "the 10 s cut" end such an item too | O6 | one enum case, three lines in `registry.cases` |
| AN5 | No code may take "a LEAVE has one block" or "one page is mounted" as given | Pop of several | a test |
| AN6 (Compose player) | 1. Play state lives in the session, not in `remember`. A node that is composed again starts no `in:` again: one start for each node key. 2. `onPlaced` after a new composition sets the place and starts no move. 3. `left` never depends on a node being composed. 4. Safe-area padding stays in one place at the root, so a bar can take it over | Android disposes covered screens and composes them again [measured] | nearly none: AN6 plans a session scope |
| AN9 (Swift core) | The same registry rule and the same `registry.cases` | parity | as AN5 |
| AN10 (SwiftUI replay) | 1. A play that starts in `onAppear` (risk R4) starts once for each node token: `onAppear` comes again after a pop. 2. `ScreenView(node)` can be built from any node, not only from the root. 3. The script and the workflow can take a second app | NV2 and the container | small |
| AN4 | Nothing. The schema may grow by tags | - | 0 |

### 8.2 Rows

| Row | Content | Files | Gate | After | Agent | Size |
|---|---|---|---|---|---|---|
| NV2 (done) | iOS probe (7.3), answers into this file | `experiments/ios-nav-probe/`, a workflow | the workflow run | AN10's script | Opus | M |
| NV3 | Back works in a routed Android app, one page mounted: mobile mode of `nav.zig`, guards, `nav_back`, JNI, start flags `/`, a `BackHandler`, `<boink:leave>` allowed on `android` and `ios`; `load` and `focus!` asks. One page is mounted, so a push is still held by a guard, as on the web; NV4 turns on the stack rules of 6.3 | `platforms/macos/engine/{nav,adapter,root}.zig`, `boink_engine.h`, `platforms/android/engine/{jni,jni_test}.zig`, `BoinkEngine.kt`, `Engine.kt`, `Host.kt`, `MainActivity.kt`, `boink.zon`, `wire.lock` | `macos-engine-test`, `android-engine-test`, `android-batch-replay`, `android-linux-test`, `mobile-parity`, `boink-test`, one emulator item | AN6 (same files) | Sonnet | M |
| NV4 | The stack form of the route scan; `stack`, `screen`, `bar`; recording `stack` | `zig/boink/src/{routes,schema}.zig`, `packages/mobile/*`, `tests/mobile/*`, goldens | `boink-test`, `mobile-check`, `mobile-mutants`, `mobile-parity` | NV3 | Opus | L |
| NV5 | Host rules without a container: live screens, O5 to O7, restore; the shared case file | `host/core/.../{Nav,Host,Anim}.kt`, `tests/mobile/nav/stack.cases` | `android-batch-replay` | NV4 | Sonnet | M |
| NV6 | `Navigation.kt`: `NavDisplay`, bar, guard, focus, pane title; APK limits | `host/app/.../{Navigation,Views,MainActivity,Probe}.kt`, `build.gradle.kts`, `THIRD_PARTY_LICENSES.md` | `android-apk`, `android-batch-replay` | NV5 | Opus | M |
| NV7 | Example `routes` for Android, emulator items, depth 20 (D4), user docs | `examples/android/routes/`, `tests/android/*`, `docs/GUIDE.md`, `CHANGELOG.md` | `android-linux-test`, `android-device` on the emulator | NV6 | Sonnet | M |
| NV8 | Sheets and covers on Android | as NV4 to NV7 | as they | NV7 | Opus | M |
| NV9 | Removed by the user's decision (2026-12-22): no file suffixes; one app directory for each element set (section 4.2) | - | - | - | - | - |
| NV10 | `Router.reset!`, URL schemes on Android, the parent pages of a link | `Router.roc`, `nav.zig`, `router.js`, `nav.rs`, `routes.zig`, `apk.sh` | the router specs of each host, sizes | NV7 | Sonnet | M |
| NV11 | Tabs | as NV4 to NV7 | as they | NV8, `image` | Opus | L |
| NV12 | `Navigation.swift` | `platforms/ios/host/App/` | `ios.yml` | the live iOS host, NV5. Starts from `App/UIKitStack.swift` of the probe | Opus | M |

### 8.3 In 0.0.6 or not

| Part | Recommendation | Reason |
|---|---|---|
| This design, section 8.1 | 0.0.6 | Free now, expensive later |
| NV2 | 0.0.6, done | It was the only test of D1, and it changed section 3.3 before code depends on it |
| NV3 | 0.0.6, done, the first slice | Before it, Back left a routed Android app at any depth. It needs no new word and stays useful under the stack |
| NV4 to NV7 | 0.0.8 | They change the files that AN5 to AN8 change now, |
| NV12 | with the live iOS host | It has nothing to run in |

### 8.4 NV3 as built

| Point | Design said | Built | Why |
|---|---|---|---|
| Start flags `/` | The host starts with flags that begin with `/` | The host starts with no flags. In the mobile mode the command `start` of `Router.start!` gives an empty first entry the URL `/` | Flags `/` would change `init!` for each app, also an app with no routes. The author's `init!` maps empty flags to `/` (`examples/android/routes/app.roc`) |
| JNI `nav_state`, `nav_url` | In the list | Not made | The host keeps the URLs from the asks 1 to 3: their text is the URL of the entry after the move (JNI: the index, a newline, the URL) |
| Guard held on a Back | A dropped screen has a guard (6.3) | The levels of the web and Blitz (`nav.rs`): a guard of the level of the changed part or a finer one holds a push, a replace and a pop. One page is mounted, so a push is held too, as on the web | NV4 turns on the rows of 6.3 with the stack |
| `BackHandler` | `BackHandler(enabled = held)` in the container | An `OnBackPressedCallback` of the Activity, on while `nav_back` is not 0. The Host calls `onBack` in the turn that changes the state | Without a container the preview must be off when the router takes the Back. A Compose `BackHandler` follows the state one frame late: a second quick Back was then taken and dropped (found on the emulator). The callback gives the Back to the system when its state is old |
| The first entry | Not said | Back on the first entry is never held, also under a guard | No OS lets an app refuse to leave (6.3, last row) |
| `focus!` ask | In the row | Not made | It needs a change of `Views.kt`, which `AN` rows edit now. `load` (kind 4) opens `http:`, `https:` and `mailto:` links |
| Process death | Pushes the URLs before the first frame | As designed: the host saves them in `onSaveInstanceState`; `Session.get` pushes them right after the start, before `setContent`. The pushes are the host's own (`boink_engine_nav_push`): in the mobile mode no leave guard holds them, also the guard of a page that mounts with a draft on the way | A leave guard held a restore: the page that mounted with a draft held the next push (row DEV) |
| The first entry after a restore | Not said | NV3 (NV5 restores it, 8.5). Not restored. The new process starts at its own first URL, and `Host.restore` drops the first saved URL. If the app replaced the URL of its first entry before the process died (`Router.replace!` on the first page, for example a query that holds a filter), the pages above it come back and the Back to the bottom shows the start URL of the app, not the replaced one. An app that sets the same URL again in `init` or in a task sees no difference | A restore of it needs a C entry `replace` of the host's own (`root.zig`, `adapter.zig`, `jni.zig`, `jni_fake.zig`, `boink_engine.h`, the Kotlin `Engine`, and the same for iOS). Left for NV4, which gives the host the entries of the stack (D2) and then reads the first URL from the engine |
| Sink | Not said | The lines `back`, `expect-back N` and `expect-current-location` in `step`, for the transcripts of `tests/android/` | One Back is `nav_back` and then `nav_go(-1)`, as the host does it |

For NV4: the mobile mode of `nav.zig`, `nav_back` and the asks stay. The container reads `nav_back` as the Activity callback does now, and the stack form of the tree changes only `holds` (a dropped screen, not the target URL). The Activity callback is the one place that NV6 replaces with the innermost `BackHandler` of `NavDisplay`.

### 8.5 NV5 as built

| Point | Built |
|---|---|
| Where | `host/core/.../Nav.kt` (`Screens`) and `Anim.kt`; the Swift twin is `Core/Nav.swift` and `Animator.swift`. Both run `tests/mobile/nav/stack.cases` |
| Container API (NV6, NV12) | `attach(transitionMs)`, `detach()`, `ended(key)` (Swift: `screenEnded`), `live()`, `gestureStart()`, `gestureEnd(key)` |
| No container | The exit `screen` ends at once, as before |
| A container goes, or a new one attaches | Each waiting screen gets its `left` then |
| No reported end | `left` at 1 s after the longest transition, with one log line (6.4). The 10 s cut stays |
| D2 | In a check build the host logs a line when live screens and history entries differ. The host counts the entries from the asks 1 to 3 |
| First entry after a restore (8.4) | C entry `boink_engine_nav_replace`: the host puts the saved URL back before it pushes the rest. No guard holds it |

### 8.6 NV6 as built

| Point | Built |
|---|---|
| Where | `host/app/.../Navigation.kt`: `StackView` (the `NavDisplay`), `ScreenView`, the bar, `StackBack` (O5 for each Back). `Views.kt` sends `stack` and `screen` there; a `bar` draws nothing in its place |
| Version | Navigation 3 1.0.1. 1.2.2 needs Compose 1.10; 1.0.1 keeps the app on Compose 1.9 (1.9.4 to 1.9.5). The API that we use is the same in both |
| Input of the container | The live screens of `Screens.live()` (O1), the content key `id:generation` (a String, so the saved state lives through a rotation) |
| End of a pop | The `onPop` of an entry decorator calls `screens.ended(key)`. `attach` at the first composition with 700 ms times the duration scale, `detach` when the container goes |
| Back | Three handlers, the last one first: the guard `BackHandler(enabled = back == 2)` (no preview), the handler of `NavDisplay`, the Activity callback (it takes the Back in the frame before the container shows a new screen, and in an app with no stack). All three call `StackBack.completed()`: the screen on top at the start of the gesture (`transitionState` of the dispatcher, or `handleOnBackStarted`) must still be on top. When nothing is under the top screen the system takes the Back; inside Compose that is `moveTaskToBack` |
| Bar | Material `TopAppBar`, `LargeTopAppBar` for `size={Large}`, none for `hidden`. Title: the last `<boink:title>` of the screen. The Back arrow on each screen but the first; it is a Back of its own screen (O5). Buttons of the bar with no `variant` are text buttons. A first screen with no title and no buttons has no bar. No insets: the root keeps the safe area |
| Replace | The same number of screens and a new top one: the entry has no transition |
| Focus | A push and the start of a gesture clear the focus and close the keyboard. A control in a covered screen cannot take the focus (O7) |
| Pane title | The title of the screen, as `paneTitle` of its root |
| Size | counter: apk +213 377 B, release-apk +131 465 B (`tests/android/apk-sizes.txt`) |
| Checked on the emulator (Android 16, headless) | routes: draws the home with its bar; a push shows only the new screen; Back key, the bar arrow and a full edge swipe pop; a cancelled swipe shows the page below and brings the top back with its state; under a guard a swipe shows no preview and the page asks; rotation keeps the screen and its draft; a push closes the keyboard; Back at the first entry leaves the app. No made-up `left` and no D2 line in the log |
| Not done | `tests/android/nav.py` still expects one mounted page (NV7). TalkBack reading of the pane title, O5 with a real finger, process death (NV7) |

### 8.7 NV7 as built

| Point | Built |
|---|---|
| Device items | `tests/android/nav.py` reads `screens`, `shown` and `back` of the probe and the top screen of the mirror. New items: `bar`, `swipe`, `cancel`, `guardswipe`, `pushswipe` (the probe clicks while an injected finger holds the gesture), `pane`, `deep` |
| Probe | `a11y` also gives `panes`; a script click goes to the screen on top; `shown` counts each composition, so a late disposal does not remove the new one |
| Found and fixed | Back on the first screen and a quick start: the finished Activity was destroyed after the new one composed, and its `detach` ended the new container, so a pop did not wait for its transition. `Screens.attach` now gives a number, and `detach` of an older one does nothing |
| Guide | "The native stack on a phone" |
| Process death with the container | The items `kill` and `restore` (`am kill`, then the launcher): the stack of 3 and of 5 screens comes back, and a guard holds again |

D4, a stack of 20 screens:

| Measure | 2 screens | 20 screens | Where |
|---|---|---|---|
| Hole calls of one write in the top page | 11 | 11 | recording sink, `examples/android/routes` |
| Records of that write | 1 (`TEXT`) | 1 (`TEXT`) | same |
| Live blocks | 10 | 83 | same |
| Hole calls of one push (to this depth) | 17 | 215 | same |
| Click to applied turn, median of 20, two runs | 2.0, 2.0 ms | 3.0, 1.0 ms | emulator (Android 16, x86_64), debug build, item `deep` |
| PSS of the process | 75 MB | 86, 87 MB | same |

A write costs the same calls at both depths, and its time differs by less than the two runs do. Memory grows by about 0.6 MB a screen of this small page. A push and a pop call the holes of each entry, so their cost is linear in the depth. Freezing covered blocks is not needed.

### 8.8 NV8 as built

| Point | Built |
|---|---|
| Author form | Section 4.6: `screen : Mobile.Screen` (`present`: `Push`, `Sheet`, `HalfSheet`, `Cover`). The route scan makes `present_of` and the attribute only when a page declares `screen`; the text of the other routers is the same as before |
| Wire | Attribute `present` on `screen`, group `PRESENT` (`push`, `sheet`, `half-sheet`, `cover`). Version 1; the lock is refreshed in place |
| Host rules | `Screens.present`, `groups` (M1), `closeCount` (M2, M3; 0 for a push, the first screen and a screen that left), `Host.closeModal` (one `nav_go(-n)` in the call). Kotlin and Swift run the same stack cases |
| Sheet | Material 3 `ModalBottomSheet` (1.4.0), a window of its own. `confirmValueChange` of the sheet state is the one place for a drag down, a tap on the scrim and the sheet's own Back: it calls `closeModal` and lets the sheet go only when the screen left. `shouldDismissOnBackPress = false`: the Back of the sheet's window goes to a `BackHandler` in the sheet, then to the `NavDisplay` of the sheet's own stack (pushes in the sheet). Its dispatchers are those of the sheet's window (`ComponentDialog`) |
| Cover | A Compose `Dialog` at the full size, no window animation and no dim; the stack slides in from the bottom in 300 ms (none under reduced motion). No drag |
| End of the hide (M4) | After the hide, `ended` for each screen of the group, then the window goes. No made-up `left` on the emulator |
| Bar | The first screen of a sheet or a cover has a close (Material Symbols `close`) in place of the arrow; a cover has its bar also with no title |
| Checked on the emulator (Android 16, headless) | Group `sheet` of `android-device`, 10 items: a half sheet opens at half the height and goes up with a drag; a full sheet at the top; Back, a drag down, a tap on the scrim, the X and `Router.go!(-1)` close; a push in a sheet and its pop; a draft holds Back and a drag (the sheet stays and asks), `leave` closes; a cover closes with its button and with Back; a rotation keeps the sheet and the draft |
| Not done | iOS (NV12: `sheet(item:)`, `fullScreenCover`, `presentationDetents`, `interactiveDismissDisabled`). The predictive Back preview of a sheet (Material's own) is off, because the sheet's Back is the router's. TalkBack reading of a sheet |

### 8.9 NV11 as built

| Point | Design said | Built | Why |
|---|---|---|---|
| Icon | `icon : { android, ios }` | One `icon : Str`, the `asset` of an `image`: an image of the app with that name (Android drawable), else a system symbol (iOS: the SF Symbol; Android: a Material symbol of the host, by the Material name or the SF Symbol name) | One router text and one op stream for both OSes; the host finds the image |
| `image` | Needed for tab icons (V2) | The Android host draws it (`AssetImage` in `Navigation.kt`); a tab icon takes the color of its place. A name that the host does not know draws nothing | |
| `Router.roc` | In the files of the router | Not changed. The generated code parses the `tab` event, and its `init!` sends `tabs` | Only the tabs form needs them |
| Generated router | Not said | The tabs form when the root layout has `tabs`: `<tabs>`, one `<tab title selected>` for each, its `<image>` and its own `<stack>`. `Model` has `tab` and `tabs`; a tab has no entry before its first selection. Other targets ignore `tabs` | |
| Engine | One list for each tab | `nav.zig` keeps the list of the active tab and parks the others. A guard of a screen belongs to its tab. A tab change ends a held navigation. `selectTab` is not held by a guard | |
| Host (Kotlin) | `Nav` is the one of the active tab | `Screens` reads the stack of the selected tab; events of the other tabs are dropped. `TabsView`: a Material `NavigationBar` below the stack, and a saved state for each tab. A tap on the active tab does nothing | |
| Process death | Not said for tabs | The saved stack has the entries of each tab and the active tab. A new process selects each tab, restores its entries, then selects the active tab | |
| Swift core | | The same tab rules (stack of the selected tab, events of the other tabs dropped). The iOS container is not built (NV12) | |
| Tests | As NV4 to NV7 | `tests/boink/routes_tabs`, `tests/android/tabs.steps` (step `tab K`), stack cases, typing cases N29 and O7, corpus `tabs` of `mobile-parity`, group `tabs` of `android-device` (`tests/android/tabs.py`) | |

The ownership rule. A tab owns the URLs whose path is its root path or begins with its root path and a `/`. The longest root wins. `/` owns only itself. The query and the fragment are not read. A URL that no tab owns stays in the active tab.

| Move | With tabs |
|---|---|
| Start | The tab that owns the first URL is active, else the first tab |
| A push of a URL of another tab | That tab is selected (it mounts at its root if new), then the push. Dropped when it is the top of that tab already |
| A replace | Stays in the active tab |
| Back or `go(-1)` at the root of a tab that is not the first | Selects the first tab. No screen is dropped |
| `reset`, link | The tab of the last URL (else the active tab) is selected. The pages of the list that another tab owns are left out, also the parents of a link. The list is the stack of that tab; the other tabs do not change |

Open items:

| Item | Note |
|---|---|
| iOS container | NV12: the tab bar and the containers of each tab |
| Restore after process death | The host pushes the saved URLs again. An entry that `Router.replace!` changed to a URL of another tab selects that tab at the push, so the restore can switch tabs and put the pages above it in that tab |

### 8.10 NV12 as built

| Point | Design said | Built | Why |
|---|---|---|---|
| Where | `Navigation.swift` | `host/Render/Navigation.swift` (UIKit), `Render/Stack.swift` (`StackView`, `ScreenPage`, `TabsView`, the names that MI3 gave), `Core/Container.swift` (the rules with no UIKit) | The replay app and the live app share Render |
| Stack | `UINavigationController` in a representable, one `UIHostingController` per screen | As designed: `StackController` (the owner of one `stack`) holds a `GroupController` (a `UINavigationController`) for each group of M1, and a `ScreenController` (`UIHostingController`) for each screen, by node key. It syncs with the tree after each change (`withObservationTracking`), never during a transition | 3.3 |
| Kind of a change | `setViewControllers(_:animated:)` | `StackMove`: push and pop animate; a replace (same count, new top) and the first screens do not; another change (reset, link) is one animated change | 6.4 |
| End of a transition | Completion of the coordinator, then `left` | `Container.ended`: after the transition, `screenEnded` for each screen that no group shows. `containerCame`/`containerGone` count the containers (one per tab that showed); the first attaches the animator, the last detaches it | O6 |
| Back | Gesture delegates, `navigationBar(_:shouldPop:)`, `popToViewController` | As designed, plus `popToRootViewController` and `accessibilityPerformEscape`. The swipe starts only when `nav_back` is 1. The menu sends one `nav_go(-n)` (`backMenu`, O5) | |
| Sheets, covers | `sheet(item:)`, `fullScreenCover`, `presentationDetents`, `interactiveDismissDisabled` | UIKit presentation of the group's `GroupController`: `.pageSheet` with the detents `[.large]` or `[.medium, .large]` (grabber), `.fullScreen` for a cover, `isModalInPresentation` while `nav_back` is 2. `presentationControllerDidAttemptToDismiss` sends the close (the page asks); `presentationControllerDidDismiss` sends `closeModal` (a guard that came during the drag presents it again) | One owner for the stack and its modals: no change during a presentation, and the end of a dismissal gives the `left` of its screens (M4) |
| Bar | Navigation item from the tree | Title, large title, bar buttons (`UIBarButtonItem`, a press of the `button`), the close (X) of the first screen of a modal; hidden by `Container.barShown` (as Android) | |
| Tabs | The tab bar and the containers of each tab | SwiftUI `TabView`; the selection is the tree's, a tap calls `selectTab` | |
| Links | `onOpenURL` | `onOpenURL` → `Core/DeepLink.swift` (the vectors of `tests/deeplink/cases.tsv`) → `boink_engine_nav_link`. `scripts/ios.sh link --scheme NAME` adds `CFBundleURLTypes` | |
| Tests | | `ios-core-test` (container rules, cut, deep link), replay of the recordings `routes`, `sheets`, `tabs` in the simulator, the live probe `nav:` with `tests/ios/nav_check.py` (job `live`) | |
| Not done | | Restore after process death (scene storage). A real swipe (XCUITest), the Back menu by a finger, iPad, rotation, Reduce Motion look | No device; the probe takes the same paths as a tap |

## 9. Questions for the user

| # | Question | Recommendation |
|---|---|---|
| Q1 | NV2 (iOS probe) and NV3 (Back works on Android) are in 0.0.6; the native stack (NV4 to NV7) is in 0.0.8 | Decided by the user, 2026-12-19; moved from 0.0.7 to 0.0.8 on 2026-12-21 |
| Q2 | On mobile a push over a page with a draft is not held, because the page stays. On the web it is held. Is the difference wanted? | Yes. It is what users of both OSes expect; a pop is still held |
| Q3 | No author-defined push transition, only `Native`, `None` and later `Zoom`. Agreed? | Yes. The native stacks cannot do it the same way, and a Compose-only one would split the views. Zoom on iOS stays possible with a guard, only in the UIKit form |

## 10. Not verified

| Item | Where it is checked |
|---|---|
| iOS 17 itself: no runner image has it. The UIKit file uses there only API of iOS 14 and older; zoom and the content swipe do not exist on 17 | a device or a downloaded runtime, before the iOS host ships |
| iOS: a real finger (flick, change of direction, a new grab while the screen runs back) | a person with an iPhone, NV12 |
| iOS: VoiceOver escape gesture, iPad, rotation, background during a transition | NV12 |
| iOS: wide horizontal scroll views against the content swipe of iOS 26 | NV12 |
| iOS: the look of a push with Reduce Motion (the events and the 350 ms are the same) | NV12 |
| `ModalBottomSheet` with an outside owner and a guard: checked on the emulator (8.8). A sheet on a real phone, with a real finger | a person with a phone |
| Scroll and gesture after a rotation; what TalkBack speaks (the pane titles are checked in the accessibility tree) | a person with a phone |
| O5 and the gestures with a real finger, on a release build | a person with a phone |
| A `<boink:leave>` in a stack: NV3 allows the word on one page; the probes of the stack form have none | NV4 |
| Size of Navigation 3 in the real APK (the number is from a small test app) | NV6: section 8.6 |
