# 1. Static files

You can add files that are not Roc code to your app, such as a stylesheet, a picture or a text file. Put such files in a directory named `www/`, next to `app.roc`. boink copies them into the site as they are.

```
www/
  base.css
  theme.css
  notes.txt
  extra/big.css
  img/dots.svg
```

A file's address is its path below `www/`: `www/img/dots.svg` is `img/dots.svg`, and `www/notes.txt` is `notes.txt`. You do not import anything. Write the address:

```html
<p><a href="notes.txt">Read the notes</a></p>
```

boink links stylesheets for you. Every `.css` file directly in `www/` gets a `<link>` in the page, in name order: `base.css`, then `theme.css`. When two rules are equally strong, the browser uses the later one, so the heading is crimson, not teal.

boink copies a `.css` file in a subdirectory, such as `extra/big.css`, but does not link it.

In CSS, `url()` starts from the directory of the CSS file, so this finds `www/img/dots.svg`:

```css
background: url(img/dots.svg);
```

Fonts work the same way, with `url()` in an `@font-face` rule.

`boink dev` serves `www/` too. When a file there changes, the page loads again by itself, with no build. The count on the button stays.

The full rules are in [the site of a web build](../../../docs/GUIDE.md#the-site-of-a-web-build).

## Try it

- Move `www/extra/big.css` up to `www/`: the heading grows.
- Rename `theme.css` to `a-theme.css`. It is now linked first, so the heading is teal.
- Run `boink build app.roc` and look in `dist/`: your files are there, next to `index.html`.

Next: [2. Your own shell](../02-shell)
