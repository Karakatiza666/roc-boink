# iOS navigation probe

Question: can an outside owner (a plain model object) own the stack of screens, and can it accept, refuse or delay a pop, while iOS draws the container, the transition and the back gesture?

Answer: yes, with `UINavigationController` (`App/UIKitStack.swift`, 135 lines). SwiftUI's `NavigationStack(path:)` is right only while nothing is refused.

Each test runs the app in Apple's simulator. XCUITest makes the swipes and the taps. The app writes one line for each event: path setter, owner, `onAppear`, `onDisappear`, life of `@State`, finger down and up, start, release and end of the transition. The tests read that log.

| File | Content |
|---|---|
| `App/Owner.swift` | The owner: accept, refuse, delay, guard, commands at a moment of a transition, mutants |
| `App/App.swift` | The SwiftUI form and the screens |
| `App/UIKitStack.swift` | The UIKit form |
| `App/Log.swift` | The log, and the watcher that reads the transition of the `UINavigationController` below both forms |
| `UITests/Cases.swift` | The questions as tests, the same for both forms |
| `run.sh`, `device.py`, `check.py` | One job: build, boot, tests, check of the answers |

## Answers

Final run: run 50555603074 of the workflow `ios-nav-probe`. Runtimes: iOS 18.5 and 26.2 (Xcode 26.3, iPhone 16), iOS 27.2 (Xcode 27.2, iPhone 17). "All" means these three.

| # | Question | SwiftUI `NavigationStack` | UIKit form |
|---|---|---|---|
| P1 | Is the setter called only at the end of a completed swipe, never for a cancelled one? | Yes, all: one call, 1 to 3 ms after the finger lifts, before the transition ends. Exception: if the path changes during the swipe, a cancelled swipe can call it too (18.5 and 26.2, see P6) | Yes, all |
| P2 | If the owner changes nothing, does the popped view come back? | No, all. The container stays one screen short, and the next Back is wrong too. If the owner also makes SwiftUI read the path again (a counter in the body), a screen comes back, but it is a new view: its `@State` is lost | Yes, all. The same view is pushed again; its state lives |
| P3 | Does `navigationBarBackButtonHidden(true)`, set while the screen shows, stop the swipe? | Edge swipe: yes, all. Content swipe: yes, 26.2 and 27.2 (18.5 has none). With the zoom transition: no, all. If the guard turns on while the finger is down: as P2 | Yes, all, also with zoom: the gesture does not start. If the guard turns on while the finger is down: the pop is refused, the screen comes back with its state |
| P4 | Does `onDisappear` of the popped view come once, after the transition? | Yes, all, for swipe, Back button and pop by code. But `onDisappear` also comes for each covered screen at a push, and does not come at a pop of several for the screens in the middle | The container reports `left` once for each screen, also for the middle ones |
| P5 | Do scroll, focus and `@State` of the covered view live? | Yes, all. Focus comes back by itself after the pop | The same |
| P6 | Path change during a swipe; push during a pop | By code during a code transition: right, all. During a swipe: 18.5 ends with a container that differs from the path (push with a completed and with a cancelled swipe, replace). An owner that knows which screen the gesture started on, and refuses with a forced update, ends right, but SwiftUI then makes the screens again, and the start of the gesture can only be read from UIKit. 26.2 and 27.2 end the swipe and follow the path, but on 26.2 a finger that lifted during the new push popped the new screen in 1 of 2 runs | Right, all. The change waits for the end of the transition |
| P7 | Path change without animation | Yes, all: `Transaction.disablesAnimations`. A replace of the top never animates | Yes, all: `setViewControllers(_:animated: false)` |

| More | SwiftUI | UIKit |
|---|---|---|
| Long press on Back, then "Root" from depth 3 | One setter call with the new path, one transition, all | One call of `popToViewController`, which the form gives to the owner. All |
| The same with a guard on a screen below | The menu does not open when a covered screen has the Back button hidden, all. It opens when the guard is not forwarded (mutant `accept`). So nothing is popped, but the user gets no question | The stack goes back to the guarded screen and stops there, in one transition. All |
| Zoom: cancel; held against edge, content and downward swipe | Cancel right. Held: not stopped (edge and down: all; content: 26.2 and 27.2). The container loses the screen, the owner keeps it | All right: `ZoomOptions.interactiveDismissShouldBegin` refuses. On 18.5 a content swipe does nothing with zoom, held or not |
| Reduce Motion (set with `defaults write com.apple.Accessibility`, the app reads it as on) | Same events, same times. The push still reports an animation of 350 ms. The look was not checked | The same |

## Evidence

`0005281` is milliseconds since the start of the app. UIKit form, 18.5, completed edge swipe:

```
5278 touch up x=334
5280 T release cancelled=false percent=81
5281 gesture pops id=2
5281 owner [1,2] -> [1] (accept)
5659 T done cancelled=false
5677 left id=2
```

SwiftUI, 27.2, zoom transition, Back button hidden, content swipe. The owner has 3 screens with the root, the container 2:

```
8092 touch down x=121
8258 T start interactive=true from=Screen 2 to=Screen 1
9369 set old=[1,2] new=[1]
9370 ask id=2
10570 onDisappear id=2
10579 state freed id=2
12924 state entries=[1,2] count=3 uikit=2 [Root,Screen 1]
```

UIKit form, the same swipe:

```
8442 gate zoom willBegin=true free=false
12042 state entries=[1,2] count=3 uikit=3 [Root,Screen 1,Screen 2]
```

## What the UIKit form must do

| Rule | Reason, seen in a run |
|---|---|
| Ask the owner at the release (`notifyWhenInteractionChanges`), and only for the interactive `willShow` | On a cancel UIKit calls `willShow` again for the screen that stays, and then the coordinator is not interactive. A host that takes this for a pop pops on each cancelled swipe |
| Refuse in three places: the delegate of both gesture recognizers, `navigationBar(_:shouldPop:)`, `popToViewController` (the menu) | Each is the only way for its input |
| Give the zoom its own guard, `interactiveDismissShouldBegin` | The delegate of the recognizers is not asked for the downward swipe |
| Change nothing during a transition; compare owner and container at its end | Covers push, pop and replace during a swipe, a refused pop and a late guard |
| Keep one view controller for each screen until `left` | The state lives through a refused pop |

`navigationBar(_:shouldPop:)` is declared by `UINavigationBarDelegate`. That a subclass of `UINavigationController` gets it for its own bar is long-standing behaviour, not a documented promise for this class; the test `P3.button` is the check.

## Can the tests fail?

| Mutant | What it does | Answers that turn to "no" |
|---|---|---|
| `accept` | The owner accepts each pop and forwards no guard | P3 edge and content, guard below the top |
| `long` | The cancelled swipe goes the full way | P1 cancel |
| `animate` | The quiet transaction animates | P7 push, pop |
| `fresh` | The covered screen is made again | P5 state, scroll |
| `twice` | Each end is reported twice | P4 Back, code, pop of two |

All are killed in both forms on the three runtimes (`check.py mutants`). No mutant aims at P6, at the SwiftUI replace (it never animates) or at the Back button case of P3.

## How sure

| Limit | What it leaves open |
|---|---|
| A swipe of XCUITest is one straight line at constant speed. It is not a finger | Flicks, a finger that turns round, a second finger, a new grab while the screen runs back |
| iOS 17 is the minimum, and no runner image has it | All answers for 17. The UIKit form uses there only API of iOS 14 and older; zoom (18) and content swipe (26) do not exist there. Run the probe on a device or a downloaded runtime before release |
| Most cases ran once or twice on each runtime | Rare races |
| Small app, no Boink engine, `List` as the only scroll view | Wide horizontal scroll views against the content swipe; long turns on the main thread |
| Not tested | iPad, rotation, VoiceOver and its escape gesture (it must ask the owner), app in the background during a transition, the look of the transitions |

## Run it

The Mac job of `.github/workflows/macos.yml` runs the probe for each line `ios-nav-probe RUNTIME PART` of `ci/macos-jobs` (RUNTIME `oldest` or `newest`, PART `uikit`, `swiftui` or `mutants`), with Xcode 26.3 on the job's image. On a Mac: `experiments/ios-nav-probe/run.sh newest uikit out`. A UIKit answer that is not "yes", or a mutant that lives, fails the run; a SwiftUI "no" is only printed. The job selects Xcode 26.3, so it does not run the iOS 27.2 part of the final run above (the image `xcode-27` with Xcode 27.2). For a new iOS version, run the probe on a Mac with that Xcode.
