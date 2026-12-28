# Tutorials for Blitz, DVUI and macOS

Three tracks of lessons in `tutorial/`: `blitz`, `dvui` and `macos`. The form is that of the other lessons: one working app of 10 to 40 lines, one new idea, a `README.md` with "Try it" and "Next:".

## Decisions

| Decision | Reason |
|---|---|
| `tutorial/desktop` is `tutorial/blitz` | DVUI and macOS lessons are desktop lessons too, so the name of the platform is exact. The six lessons keep their subjects. The ci step keeps its name, `tutorial-desktop` |
| The Tutorial menu has the tracks Basics, Web, Blitz, DVUI, MacOS, Mobile | The order of the platforms in the docs. The six Blitz lessons were in no track |
| A track starts after the Basics | The Basics teach the model, handlers, blocks, components and tests. No native lesson repeats them |
| A script per lesson in `tests/tutorial/<track>/` | `scripts/tutorial-check.sh` runs it headless. The lesson directory keeps only the files that a reader needs |
| Each app stands alone | A reader can start at any lesson. Where a thread helps, the app is a small notes app that grows |

## The note of lesson 1

Blitz:

> [!NOTE]
> Blitz shares its pages with the web: the same `.boink` files, HTML and CSS. The [Basics](../../basics/01-hello) and the [Web lessons](../../web/01-fetch) teach what the two share, so do the Basics first. The Blitz lessons cover what a native window adds, and what does not carry over from the web.

DVUI (macOS has the same form):

> [!NOTE]
> Do the [Basics](../../basics/01-hello) first. They teach the model, handlers, blocks and components, which are the same here. The elements differ: DVUI has its own elements, such as `<column>` and `<label>`, and no HTML.

## Blitz

The order: a window, what is shared, what is different, then the parts that a desktop user expects, then test and release.

| # | Slug and title | The idea | The app | APIs | Left out |
|---|---|---|---|---|---|
| 1 | `01-first-window`, Your first window | The platform line makes a window of a page | The counter (kept) | `platforms/blitz`, `<boink:title>`, `boink dev` | Several windows |
| 2 | `02-same-view`, The same view | Markup and CSS are those of the web | Notes with a list (kept) | `bind:value`, `{#each}`, `<style>` | The differences (lesson 3) |
| 3 | `03-from-the-web`, From the web | Each web feature that Blitz lacks has a replacement | A booking form: a checked text field for the date, checkboxes for a choice of many | `Html` inputs, a script function that reads a date | Bugs of single CSS properties: a short table names those seen in a screenshot |
| 4 | `04-dialogs`, Dialogs | A modal `<dialog>` (kept) | Delete, confirmed | `ctx.show_modal!`, `ctx.close_modal!` | System file choosers |
| 5 | `05-keyboard`, Keyboard | Keys of the whole window (kept) | Arrow keys | `<boink:window event="keydown">` | Shortcuts with modifiers (lesson 6) |
| 6 | `06-menus`, Menus | Blitz has no menu of the system, so a menu is markup | A menu bar with one menu, closed by Escape and by a choice | `{#if}`, `position: absolute`, `onkeydown` with `e.mods.primary` | A context menu, in "Try it" |
| 7 | `07-windows`, More windows | A window is a view that is mounted | Notes and a Preferences window on one model | `pf.Window`, `{@render}`, `Window.on_close` | `Window.focus!` in "Try it" |
| 8 | `08-files`, Files | A task opens and saves a file that the user picks | A text editor | `pf.File` `pick_open!`, `pick_save!`, `read_text!`, `write_text!` | Watching a file |
| 9 | `09-clipboard`, The clipboard and other programs | Effects of the desktop are calls of the platform | Copy, paste, open a link | `pf.Clipboard`, `pf.Desktop.open!`, `notify!` | `pf.Process` (link) |
| 10 | `10-settings`, Keep settings | `Stored.local` is a file, and the model is new at each start | A font size that survives a restart | `Stored`, `<boink:persist>` or `ctx.load!` as Web lesson 2 | Databases |
| 11 | `11-images`, Images in the program | Nothing is downloaded: a picture is an asset | A picture and a CSS background | a bytes import, `Desktop.add_assets!`, `asset:NAME` | Fonts (one sentence) |
| 12 | `12-pages`, Pages | The file router in a window (kept, was 5) | Two pages with a Back button | `Router`, `Route` | Parameters and guards |
| 13 | `13-testing`, Testing | `expect` tests the view, a script tests the window's document | A counter with both | `TestHost`, `--boink-ui`, `--boink-screenshot` | The harness of the repository |
| 14 | `14-release`, A release build | One executable (kept, was 6) | The counter | `boink build --opt=size`, `--target` | Installers |

## DVUI

The order: a window, layout and looks, input, then the strengths of DVUI (long lists, keys, menus, overlays, windows), then files and drawing, then test and release.

The platform of the checkout builds only an archive, so `boink dev` on a lesson directory of the checkout builds the window host first (Linux only). Lesson 1 shows a way that works everywhere: make one project with `boink new my-app --platform=dvui` and copy the lesson's `Page.boink` into it.

| # | Slug and title | The idea | The app | APIs | Left out |
|---|---|---|---|---|---|
| 1 | `01-first-window`, Your first window | A `<window>` with native widgets | A counter | `window`, `column`, `label`, `button` | Styling |
| 2 | `02-layout`, Rows and columns | A row or a column shares its space | A form frame with a sidebar | `row`, `column`, `width="fill"`, `gap`, `pad`, `scroll` | `flex`, `grid` (link) |
| 3 | `03-style`, Style with CSS | A stylesheet in the program, classes on elements | A card with a state class and hover | `stylesheet`, `class`, `class:`, `css=` | Tailwind |
| 4 | `04-fields`, Fields | One binding per kind of input | A settings form | `text_input`, `checkbox`, `slider`, `select`, `radio_group` | Typed fields |
| 5 | `05-long-lists`, Long lists | Only the rows in view are mounted | 10,000 rows with a filter | a lazy `{#each}` | Tables |
| 6 | `06-tables`, Tables | A click on a header sorts the list | 30 rows of numbers, sorted by any column | `table`, `table_head`, `th`, `tr`, `onsort` | `resizable`, `col_align` in "Try it" |
| 7 | `07-keys`, Keyboard shortcuts | A shortcut belongs to the window | A counter with ctrl+up, ctrl+down and Escape | `<boink:key event="shortcut">` | Raw `keydown` |
| 8 | `08-menus`, Menus | Menus are elements | File and View menus, and a context menu | `menu_bar`, `menu`, `menu_item`, `context_menu` | Submenus in "Try it" |
| 9 | `09-dialogs`, Dialogs and toasts | An overlay is mounted by the model | Delete with a question, then a toast | `dialog`, `toasts` | `popover`, `tooltip` in "Try it" |
| 10 | `10-windows`, A second window | A child `<window>` in an `{#if}` | Notes and Preferences | `window onclose` | |
| 11 | `11-files`, Files | Tasks keep the window alive while the disk works | Open and save a text | `pf.File`, `ctx.run!` | Dropped files in "Try it" |
| 12 | `12-images`, Images | Pictures are in the program | A picture | `dvui.Asset`, `Desktop.add_assets!`, `image` | Icons as fonts |
| 13 | `13-drawing`, Draw on a canvas | Shapes are a function of the model | Dots where the user clicks | `Dvui.canvas`, `{@render}`, `Dvui.on_pointer` | `render` and shaders |
| 14 | `14-testing`, Testing | A script drives the real window or a headless host | The counter and a script | `--boink-test`, `screenshot` | Simulated time |
| 15 | `15-release`, A release build | One executable per system | The counter | `boink build --opt=size`, `--target` | Packages of a distribution |

Animation is left out: the docs cover it and the Motion lessons teach the directives.

## MacOS

The order: a window, layout, the look of the system, controls, lists, keys, then files and settings, motion, background work, test and release. `boink check` and `boink test` work on every system. The app itself needs a Mac with Apple silicon and macOS 15.

| # | Slug and title | The idea | The app | APIs | Left out |
|---|---|---|---|---|---|
| 1 | `01-first-window`, Your first window | AppKit controls from a template | A counter | `vstack`, `text`, `button`, `<boink:title>` | |
| 2 | `02-layout`, Stacks | Stacks, spacing and who grows | A profile card | `hstack`, `vstack`, `spacing`, `padding`, `align`, `width={Fill}` | Scroll areas |
| 3 | `03-look`, The look of the system | Semantic fonts, colors and symbols follow light and dark | A status panel | `font`, `color`, `image symbol`, `box` | Custom drawing |
| 4 | `04-controls`, Controls | A form of native controls | An order form | `form`, `text-field`, `checkbox`, `segmented`, `dropdown`, `slider`, `role={Default}` | |
| 5 | `05-lists`, Lists | A `<list>` is a table that makes only the rows in view | A selectable list | `list opening-height`, `row onselect` | Row drags |
| 6 | `06-shortcuts`, Keyboard shortcuts | A shortcut is an element with typed keys | Add and remove with Cmd | `<shortcut keys onkey>` | Menus: a template cannot add one |
| 7 | `07-files`, Files | The user picks or drops a file and the app reads it | A line counter | `file-button`, `drop-zone`, `Ctx.picked`, `io.read_file!` | |
| 8 | `08-settings`, Keep settings | `Stored` writes to the user defaults | A name that survives | `Stored`, `ctx.load!`, `ctx.store!` | |
| 9 | `09-motion`, Motion | A block that appears can move | A panel and list rows | `transition:disclose`, `animate:flip` | Springs |
| 10 | `10-workers`, Work in the background | Heavy work in a worker keeps the window alive | Count primes | `pf.Worker` | |
| 11 | `11-testing`, Testing | Tests of the view run on every system | The counter | `expect`, `TestHost`, `boink test` | Specs: only in the repository |
| 12 | `12-app-bundle`, A release build | A program, then an `.app` by hand | The counter | `boink build --opt=size`, `Info.plist`, `codesign` | Notarization (link) |

## What is checked

| Track | In `scripts/tutorial-check.sh` | By hand |
|---|---|---|
| Blitz | check, test, build, a script on the headless harness | A screenshot of a real window on a hidden display |
| DVUI | check, test, build, a script on the headless host | A script and screenshots in a real window on a hidden display |
| macOS | check, test, a build for the Linux test host, a list of steps | Nothing: no lesson ran on a Mac |
