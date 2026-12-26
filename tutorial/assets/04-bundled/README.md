# 4. Bundled files

A file in `www/` is loaded by the browser when the page asks for it. Sometimes you want a file to be part of the program itself. Roc can do that with a **file import**.

`Files.roc`, next to `app.roc`:

```roc
import "fruits.txt" as fruits_txt : Str
import "badge.svg" as badge_svg : Str
import "badge.svg" as badge_bytes : List(U8)
```

The text of `fruits.txt` is now a `Str` value in the program. `: List(U8)` gives the bytes of a file, for data that is not text. The rest of the module makes values from them:

```roc
fruits : List(Str)
fruits = Str.split_on(Str.trim(fruits_txt), "\n")

badge_url : Str
badge_url = "data:image/svg+xml,${percent(badge_svg)}"
```

`badge_url` is a `data:` address: the picture is written into the address, so an `<img>` needs no file. `percent` (in the same file) escapes the two characters that would break the address.

The page imports the module like any other:

```html
<script lang="roc">
import core.Ctx
import Files
```

```html
<img src={Files.badge_url} alt="A badge">
<p>The badge is {Files.badge_size} bytes. You picked {picked}.</p>
```

Write the file import in a `.roc` module, as here. In the script of a `.boink` file it does not work: the build says `file not found`.

When to bundle, and when to use `www/`:

- Bundle small files that the program always needs, such as a list, a table or a default text. They are there from the start, with no request and nothing to wait for.
- What the page uses is inside the wasm, so it makes the first download bigger, and a change to the file changes the whole program. Keep large pictures, sounds and data in `www/`.

## Try it

- Add a fruit to `fruits.txt` while `boink dev` runs: it builds again and the list grows.
- Change the `fill` of `badge.svg`: the badge changes.
- Run `boink build app.roc` and look in `dist/`: there is no `fruits.txt`.

Next: [5. Build.roc](../05-build-roc)
