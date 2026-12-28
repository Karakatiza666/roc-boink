# The design of the documentation website

The site is in `site/`; `site/README.md` tells how to build it and how to write a page. This file has the facts of its visual design and the reasons for its structure.

## Idea

Swiss Style: a quiet ruled grid, one sans, two values. One block on it, the counter-field, is a poster in the opposite value. The motto is "An unapologetic fusion of ideas".

## One meaning for each device

| Device | Meaning | Where |
|---|---|---|
| Thin rule, 1px | a field begins | everywhere |
| Filled panel | code | samples, inline code, the file viewer of a lesson |
| Counter-field | the poster, a menu that covers it | once on a screen; the open button joins it |
| Counter-field at half strength | what is behind, not to be used now | the page beside the open drawer |
| Filled bar | you are here | menu, sidebar |
| 8px cell, `here` colour, 700 | you are here | "On this page" |
| 8px square block on a 1px rule | where the view is | scrollbars, in the colours of the ground they stand on |
| Two discs | the holes of the logo, enlarged; they swap the two colours | the poster and what stands on it |

Do not use a device for something else, and do not add shadows, round corners or a third value.

## Grid

At 1440: 12 columns, margin 48, gutter 24, pitch 114. The poster starts at 276, the text at 460, "On this page" at 1188. Prose is at most 624px wide; code and tables use the whole text column, 460 to 1164. The text lines are 24px.

The steps follow the width of the page element (container queries, `app.css`):

| From | Change |
|---|---|
| below 800 (`max-mid`) | 4 columns, margin 24, gutter 16; the sidebar is a list that opens, the header is one line with a drawer |
| below 1360 (`wide`) | the sidebar takes 3 columns, headings stack above the text, "On this page" stands before the text |
| above 1632 | the content stops growing and is centred, with the header and the menus; the poster still runs to the right edge, and the sidebar's bar still starts at the left one |

A section has a rule over the full article, its heading 8px under it, 40px to the text (32 below 800) and 32px after it. The label of a note and "Try it" hang in the column of the headings.

## Type

Archivo for all but code, Geist Mono for code, ligatures off. Both come from npm and are served by the site.

| Text | Size/line, weight |
|---|---|
| Poster | by the length of the title (`Poster.boink`), 900. Below 800 one line of at most 108px or two of 54px |
| Motto | 30/32, 900 |
| h2, previous, next | 24, 700 |
| Menu names | 20, 700 |
| Text | 17/24 |
| h3 | 17/24, 700, in the text column |
| Navigation, code | 15/24 |

The poster is at most 400px high from 800px on. Below 800px its height is 130px. The line with the logo is not part of these heights. From a poster width of 1290px on, the type and the discs do not grow.

The length of a title says nothing of its letters, so the size has a limit: the longest word, whose width `TitleWidth.roc` has from the advances of the letters, stays clear of the right edge. `node poster-test.mjs` measures every title at many widths.

A title of punctuation, such as `{#each ...}`, drops its dots, and its first brace hangs in the column before the title, cut by the edge of the field. Below 800 the brace starts 6px from the edge and is whole.

## Colour

| Token | Light | Dark |
|---|---|---|
| `bg`, `on` | `#eef8fb` | `#162346` |
| `ink`, `field` | `#162346` | `#eef8fb` |
| `soft` | `#4b597d` | `#a9b8d6` |
| `rule` | `#162346` | `#8c9dc3` |
| `panel` | `#dfeef4` | `#1f2e56` |
| `onrule`, rules on the field | `#6f81ab` | `#162346` |
| `here`, links and the current place | `#1a2bcb` | `#00bfff` |
| code: marks, comments | `#56648a` | `#9dadd0` |
| code: types, components, directives | `#006a94` | `#6fd3ff` |
| code: strings, numbers | `#3a37c4` | `#b3baff` |

Dark `here` is the cyan of the logo. Light `here` is its indigo, made brighter, as the original is too near to the ink. Keywords and template braces are ink, 600. The samples carry kinds, not colours, so a theme switch needs no new render.

## Logo and discs

The logo is `favicon.svg` with an outline of 8px, white in light and black in dark. It stands on the edge of the sidebar.

The radius of a disc is about half the height of the poster. The centres of the discs are 2.3 radii apart on the logo's slope of 12 degrees. A disc swaps the two values in all that it lies over: the field, the title, the crumb, and the search field, theme switch and "GitHub" of the header. Where both lie, the values are swapped twice, so they are as with no disc. Each disc can be dragged; its centre stays in the poster. A double click puts both back. The places are kept from page to page and over reloads: `site.js` stores them once, when a drag ends, in percent of the poster, and puts them on `<html>` before the first paint. A double click removes the entry.

The swap is not a second copy of the content. Two layers over the poster take no pointer and are cut to the part that is in one disc only (`mask-composite: exclude`): `difference` with white, then `plus-lighter` with `--mirror`, the field plus the page colour less white. Together they make `field + on - colour`, which swaps the two colours exactly and mirrors a soft colour between them. So a control exists once, its text and caret are inverted too, and it needs no script. The order of the layers: the header's controls under them, the menus and the result list over them. The layers are outside the box with `container-type`, so the poster's width is a length there (`--pw` in `app.css`), not `cqw`. With forced colours and in print there are no discs. When the two centres coincide to the pixel, the rim shows as a hairline.

## Header and menus

The header scrolls away; "On this page" stays. A menu covers what lies under it, and nothing else on the page changes. It moves inside a box that stands at the header's lower edge and clips it, so that the edge is still while the menu slides. A menu has the page's columns: name, what it covers, number of pages. A platform's number counts its own pages, without the shared ones. The Docs menu has the platforms, the Tutorial menu its tracks. The motto stands beside the Docs menu only. The Tutorial menu has no Blitz.

Escape closes a menu and gives the focus back to its button. A click outside and a link close it too. Without JavaScript a menu is open while it has the focus or the pointer. The theme is the system's until the reader switches it; `site.js` sets it before the first paint.

A mouse or a pen that hovers opens a menu; a finger taps, and the keyboard presses Enter or Space. The times are in `SiteHeader.boink`, the rules in `Menus.roc`: the pointer has to rest 80 ms on a button, so one that crosses the header opens nothing; from one button to the other it changes after the same 80 ms, with no slide, and a pointer that passes over the other button into the open menu changes nothing; it closes 150 ms after the pointer has left the button and the menu, so the way between them does not close it. The first click of a mouse on a menu that hover opened keeps it open. The menu slides out from under the header and back in 200 ms; a change from one menu to the other does not slide, and neither does anything with reduced motion. The page does not move.

The name of the platform over the list of pages is a second button of the Docs menu (`PlatformButton.boink`). It is an `<h2>` with a button in it. Hover, leave, click and Escape work as on "Docs", with the same times. The list is not sticky, so while the name is in view, the menu under the header is in view too, except for at most a part of its edge. The name lies over the open menu, so it stays under the pointer. A menu that the name opens with a click or a key moves the focus to its first row, because the menu stands far before the name in the tab order. That also scrolls the menu into view. Below 800px the menu covers the name, so hover does nothing there, and a tap opens the menu.

### Below 800px

The header is one line: logo, search field, "Docs", "Tutorial", burger. The logo has no word; its link keeps the name "Boink" for a screen reader. The crumb and the section stay on the poster, in one line over the title. There is no theme switch: the theme is the system's, or the one chosen on a wide window.

The search field covers the logo and the menu buttons while it has the focus, so it reaches the burger. Escape empties and closes it. The field is in the page colour with a rule under it, 2px while it has the focus. Below 375px the closed field is only its icon.

The drawer is a modal `<dialog>` on the right, at most 360px wide, with at least 56px of the page beside it. It has what the line of the header has no room for: Search and GitHub. It is in the colours of the page, and the page beside it is under a layer of the counter-field at half strength. The panel slides and the layer fades, in and out, in 200 ms. On the way out the dialog stays modal until the time is over, as a browser other than Chromium cannot animate a dialog that closes. The search row closes the drawer at once and opens the field of the header. The close button stands where the burger is. With reduced motion the drawer and the field do not move. Without JavaScript the burger is a link to `#drawer`, and the search field is not shown.

Icons are from `@swisspost/design-system-icons`, in the text colour, 24px (20px in the search field).

## Platforms

The docs are read for a platform: Web, Blitz, DVUI, MacOS or Mobile. The sidebar, the "All pages on" panel, and previous and next have one list, with the platform's pages and the shared ones in the same sections. Its only heading is the name of the platform. The sections have one order for all platforms: Introduction, Model and handlers, Template syntax, the platform's elements (App on the web, Interface elsewhere, Navigation on Mobile), Styling, Special elements, Runtime, the platform's system (Server on the web, System elsewhere), Ship, Misc, Reference. A section with no page for the platform is not shown. A title stands once in a list.

A shared page about a feature that a platform does not have is not in the list of that platform (`without` in `Nav.roc`). It keeps its address. A reader of the platform who opens it from a link gets the list with no current page, no previous and next, and the line "Not available on MacOS." over the text.

What each platform does in its own way has a page for each platform, such as Getting started and Dev mode. What is the same everywhere is one shared page, and a page of a platform beside it has only the differences and a title that says so.

A shared page has one address, `/docs/boink/<page>`. A page of a platform chooses the platform, and a shared page shows the last choice, web when there is none or no JavaScript. `www/site.js` puts it on `<html>` before the first paint, as it does the theme, and CSS shows what is there for it (`data-for`): the pages of the platform in the list, the crumb, the mark in the Docs menu, previous and next. So the HTML of a shared page has each page of the docs once, and nothing changes after the load. A tab keeps its choice; another tab does not change it before a new load. `/docs` and `/docs/boink` go to the overview. A page that moved leaves a small page at its old address (`site/redirects.mjs`), which goes to the page of the chosen platform when each platform has one.

## Search

The header has one field for each width, with one state and one list. The list is a counter-field under the header, as a menu is: a row for each result, with platform and page ("All platforms" for a shared page, or the names of those that have it), the heading, and a part of the text with the matches in bold and underlined. The chosen row is a filled bar. From 800px the three stand on the columns of the page; below, they stack. The list scrolls by itself, so the page behind does not move.

`/` and Ctrl+K (Cmd+K) move to the field, except from another field; the arrows choose, Enter opens, Escape closes and goes back to where the reader was. It is a combobox with a listbox: the focus stays in the field. A list that loses the focus closes. A menu and the list are never both open: opening one closes the other.

The state is in the app (`Search.roc`), the matching in a JavaScript module behind a port:

| | In JavaScript (chosen) | In Roc |
|---|---|---|
| Wasm, gzip | only the list and its state | a plain matcher was 12 kB more, for each visitor |
| A key | 1 to 5 ms | 2 to 5 ms |
| Loading the index | `fetch` | `Http` in a task, which makes the whole site need JSPI |

The index is one JSON file made from the built pages (`searchindex.mjs`), about 410 kB, 135 kB with gzip.

## Structure

- One list, `Nav.roc`, has every platform, section, page and lesson. Pages that are not written stay in it, in the soft colour and with no link, so a reader sees what will come and an author does not touch the menus.
- The start page is the Overview. There is no landing page.
- Pages are Markdown. Each element is a component, `Md*.boink`, copied into the page when it builds.
- Header, sidebar and poster are one app; a link swaps the page in place. Text, sidebar and code samples are not in the wasm. Keep it so: live markup that reads `Nav.sections` puts every title into the wasm. `Nav.docs_rows` is a constant with only what the menus show.

## Lessons

Previous, next and "All lessons" stand beside the poster, where the docs have the sidebar. From 1360 the text has columns 1-5 below it (at most 624px, about 80 characters), the file tree 6-7 and the source 8-12. All lessons of the track are at the end.

| Part | Facts |
|---|---|
| Text | A heading has no rule. Beside the files it stands over its text, and the text has all five columns. Where the text stands alone, the heading is a label to the left of it, and the prose is in the middle of the window |
| Files | Tree and source are one panel, parted by a 2px line in the page colour. The source is at least 658px high (24 lines), so another file does not move the page. The gutter is 48px, on the phone 38, with numbers aligned right |
| From 1360 | The files stay in view beside a longer text. The panel is at most as high as the window, 24px from its top and bottom, and the tree and the code scroll in it. It stops before the list of lessons |
| Below 1360 | The files stand under the text. Below 800 the tree is over the source, and the panel runs to both edges |
| A lesson with no files | The text stands alone |
| All lessons | A section has as many columns as it needs with 5 to 10 lessons in each, so that a track fits in five |

The lessons of a track are numbered through, not in each section.

### The files of a lesson

The sources are in the page as coloured code, so they can be read without JavaScript: then all files stand under each other, and the tree has links to them. They are static content, so they are not in the wasm.

`<lesson-files>` (`www/site.js`) is the border to the app. The browser starts and stops it as a page comes and goes, also on Back and Forward. It changes the file at once. When the code comes into view it loads `editor.js` (CodeMirror 6, about 70 kB with gzip), which only lessons need, and an editor takes the place of the code with the same type and measures. It does not start earlier: out of view CodeMirror guesses the height of its lines, and the page would jump.

There is one view, and an editor state for each file. Read-only is a setting (`lock` in `editor.mjs`), so files can become editable with no change of the design.

Colours: the build makes them with Shiki, from the TextMate grammars of the editors. The editor reads text and colours from the page and shows them as decorations with the classes of the samples (`.tok-k`), so both themes come from `app.css`. When a file is edited, the decorations move with the text, but new text has no colour. To edit, load Shiki in the browser with its JavaScript regex engine and the grammars `roc` and `boink`, at the first edit, and replace the field `colours` by one that colours again from the changed line to the first line that ends in the same grammar state as before. `highlight.mjs` has the rules from scopes to kinds, so the colours stay the same.

## Open

- Icons: `site/icons.mjs` is a stand-in for a plugin that makes a webfont.
- The colours of the lines (a colour for each platform) are not used.
