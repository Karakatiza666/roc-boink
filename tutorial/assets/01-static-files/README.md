# 1. Static files

A stylesheet, a picture or a text file is not Roc code, but the page needs it. Put such files in a folder named `www/`, next to `app.roc`. Boink copies them into the site as they are.

```
www/
  base.css
  theme.css
  notes.txt
  extra/big.css
  img/dots.svg
```

A file's address is its path below `www/`: `www/img/dots.svg` is `img/dots.svg`, and `www/notes.txt` is `notes.txt`. There is nothing to import. Just name the address:

```html
<p><a href="notes.txt">Read the notes</a></p>
```

Stylesheets are linked for you. Every `.css` file directly in `www/` gets a `<link>` in the page, in name order: `base.css`, then `theme.css`. When two rules are equally strong the later one wins, so the heading is crimson, not teal.

A `.css` file in a subfolder, such as `extra/big.css`, is copied but not linked.

In CSS, `url()` starts from the folder of the CSS file, so this finds `www/img/dots.svg`:

```css
background: url(img/dots.svg);
```

Fonts work the same way, with `url()` in an `@font-face` rule.

`boink dev` serves `www/` too. It does not refresh the page by itself when a file there changes: reload the browser. The count on the button stays.

The full rules are in [the site of a web build](../../../docs/GUIDE.md#the-site-of-a-web-build).

## Try it

- Move `www/extra/big.css` up to `www/` and reload: the heading grows.
- Rename `theme.css` to `a-theme.css` and reload. It is now linked first, so the heading is teal.
- Run `boink build app.roc` and look in `dist/`: your files are there, next to `index.html`.

Next: [2. Your own shell](../02-shell)
