## The Markdown package of Boink: `Md.parse` gives the blocks of a Markdown text (CommonMark
## 0.31.2 with GFM tables) as a plain tree (`Md`, the stable API; GFM extended autolinks with an option). `Block`, `Hole`, `Inline`, `Pos`, `Slug` and `Src` are
## exposed for the build plugin (plugins/markdown), not stable.
## Release name `roc-boink-markdown`; apps import it as `md`.
package [Block, Hole, Inline, Md, Pos, Slug, Src] {}
