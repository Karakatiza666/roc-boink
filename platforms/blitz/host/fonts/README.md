# The host's bundled font

`NotoSans-Regular-subset.ttf` and `NotoSans-Bold-subset.ttf` are **Noto Sans** (version 2.004,
Copyright 2015 Google LLC), licensed under the **SIL Open Font License 1.1** (`OFL.txt`). Noto
has no Reserved Font Name, so a subset keeps its name.

They are subsets (about 24 KB each) of the Debian `fonts-noto-core` files
`/usr/share/fonts/truetype/noto/NotoSans-{Regular,Bold}.ttf`, made with fontTools 4:

```sh
pyftsubset NotoSans-$W.ttf \
  --unicodes="U+0020-007E,U+00A0-00FF,U+0131,U+0152-0153,U+02C6,U+02DA,U+02DC,U+2000-206F,U+2190-2193,U+2212,U+2215,U+20AC,U+2122,U+2026,U+FEFF,U+FFFD" \
  --layout-features='kern,liga,calt,ccmp,locl,mark,mkmk' --no-hinting --desubroutinize \
  --output-file=NotoSans-$W-subset.ttf
```

Use: the headless test harness (`app --boink-ui`, `uiscript.rs`) lays out and paints with these two
faces only, system fonts off (`fonts.rs`), so rect and pixel goldens are the same on every machine.
Every generic family (`sans-serif`, `serif`, `monospace`, `system-ui`, ...) maps to Noto Sans.
Characters outside the subset (CJK in the IME tests) have no glyph: they are laid out with the
`.notdef` advance, the same everywhere. The window uses the system fonts plus these
(`BOINK_FONTS=bundled` makes the window use only these, as the tests do).
