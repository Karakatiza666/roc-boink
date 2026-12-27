# The design of the documentation website

The site is in `site/`; `site/README.md` tells how to build it and how to write a page. This file has the facts of its visual design and the reasons for its structure.

## Idea

Swiss Style: a quiet ruled grid, one sans, two values. One block on it, the counter-field, is a poster in the opposite value. The motto is "An unapologetic fusion of ideas".

## One meaning for each device

| Device | Meaning | Where |
|---|---|---|
| Thin rule, 1px | a field begins | everywhere |
| Filled panel | code | samples, inline code, the file viewer of a lesson |
| Counter-field | the poster, and the menu that covers it | once on a screen; the open button joins it |
| Filled bar | you are here | menu, sidebar |
| 8px cell, `here` colour, 700 | you are here | "On this page" |
| 8px square block on a 1px rule | where the view is | scrollbars |
| Two discs | the holes of the logo, enlarged | poster only |

Do not use a device for something else, and do not add shadows, round corners or a third value.

## Grid

At 1440: 12 columns, margin 48, gutter 24, pitch 114. The poster starts at 276, the text at 460, "On this page" at 1188. Prose is at most 624px wide; code and tables use the whole text column, 460 to 1164. The text lines are 24px.

The steps follow the width of the page element (container queries, `app.css`):

| From | Change |
|---|---|
| below 800 (`mid`) | 4 columns, margin 24, gutter 16; the sidebar is a list that opens |
| below 1360 (`wide`) | the sidebar takes 3 columns, headings stack above the text, "On this page" stands before the text |
| above 1632 | the content stops growing; the poster still runs to the right edge |

A section has a rule over the full article, its heading 8px under it, 40px to the text (32 below 800) and 32px after it. The label of a note and "Try it" hang in the column of the headings.

## Type

Archivo for all but code, Geist Mono for code, ligatures off. Both come from npm and are served by the site.

| Text | Size/line, weight |
|---|---|
| Poster | by the length of the title (`Poster.boink`), 900 |
| Motto | 30/32, 900 |
| h2, previous, next | 24, 700 |
| Menu names | 20, 700 |
| Text | 17/24 |
| h3 | 17/24, 700, in the text column |
| Navigation, code | 15/24 |

A title of punctuation, such as `{#each ...}`, drops its dots, and its first brace hangs in the column before the title, cut by the edge of the field.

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

The centres of the discs are 2.3 radii apart on the logo's slope of 12 degrees. A disc is a mask over a second copy of the title in the other value, so words invert where it passes. Each disc can be dragged; its centre stays in the poster. A double click puts both back. The place is kept while the reader goes from page to page, and not over a reload.

## Header and menus

The header scrolls away; "On this page" stays. A menu covers the poster and has the page's columns: name, what it covers, number of pages. The motto stands beside the Docs menu only. The Tutorial menu has no Blitz.

Escape closes a menu and gives the focus back to its button. A click outside and a link close it too. Without JavaScript a menu is open while it has the focus or the pointer. The theme is the system's until the reader switches it; `site.js` sets it before the first paint.

## Structure

- One list, `Nav.roc`, has every group, section and page. Pages that are not written stay in it, in the soft colour and with no link, so a reader sees what will come and an author does not touch the menus.
- The start page is Boink's Overview. There is no landing page.
- Pages are Markdown. Each element is a component, `Md*.boink`, copied into the page when it builds.
- Header, sidebar and poster are one app; a link swaps the page in place. Text, sidebar and code samples are not in the wasm. Keep it so: live markup that reads `Nav.docs` puts every title into the wasm. `Nav.docs_rows` is a constant with only what the menus show.

## Open

- Search: the field is disabled and says "Search (soon)". It needs an index.
- Lessons: the Tutorial menu lists the groups with no links. Their design: previous, next and all lessons beside the poster; text in columns 1-5, file tree 6-7, source 8-12; tree and source are one panel, parted by a 2px line in the page colour. The source pane is at least 658px high, so that another file does not move the page. The gutter is 48px, with numbers aligned right.
- The colours of the lines (a colour for each platform) are not used.
