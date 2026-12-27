# 4. Bundled files

This lesson shows how to make a file part of the program with a **file import**. The browser loads a file in `www/` only when the page requests it, but a bundled file is inside the program.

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

`badge_url` is a `data:` address. The address contains the picture, so an `<img>` needs no file. `percent` (in the same file) escapes the two characters that would break the address.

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

A file import works in the `<script>` of a `.boink` file too. The path starts at the directory of the file that has the import.

Choose between a bundled file and `www/` as follows:

- Bundle small files that the program always needs, such as a list, a table or a default text. The program has them from the start, so there is no request and nothing to wait for.
- The WebAssembly program contains the bundled data that the page uses. This data makes the first download bigger, and a change to a bundled file changes the whole program. Keep large pictures, sounds and data in `www/`.

## Try it

- Add a fruit to `fruits.txt` while `boink dev` runs: boink builds again and the list grows.
- Change the `fill` of `badge.svg`: the badge changes.
- Run `boink build app.roc` and look in `dist/`: there is no `fruits.txt`.

Next: [5. Build.roc](../05-build-roc)
