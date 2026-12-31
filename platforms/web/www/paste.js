// paste.js: the web host of `<boink:paste>`, a paste that no text field takes.
// An add-on: runtime.js calls the page's importer, `await options.addons.paste()`, the first time
// an app mounts one, then `paste(files)` (`files` the picked files by id, `files.next` the next
// id), which returns the handler: `(0, go)` calls `go(data)` for each paste while it is the newest
// one mounted, and gives the stop function. `boink build` puts it in a site only for a wasm with a
// `<boink:paste>`.
//
// The data is that of `Files.pasted` (packages/core/Files.roc): `text\nTEXT`, `too-large`, or
// `files\n0\n` and an `ID\tSIZE\tMIME\tNAME` line for each file.

// A pasted text that is longer, in bytes of UTF-8, is `too-large`.
const MAX_BYTES = 1 << 20;

export function paste(files, _prefix, _root, _module, signal) {
  const listeners = [];
  const takesText = (n) =>
    n.isContentEditable || n.localName === 'textarea' || (n.localName === 'input' && /^(text|search|email|url|tel|password|number)$/.test(n.type));

  function read(clipboard) {
    const text = clipboard.getData('text/plain');
    let got = [...clipboard.files];
    // A bitmap on the clipboard is a file that the browser names `image.png`. A text that the
    // source put with it (a table of a spreadsheet) wins over that picture of it.
    if (got.length === 1 && got[0].name === 'image.png' && got[0].type === 'image/png') {
      got = text && text !== 'image.png' ? [] : [new File(got, 'Pasted picture.png', { type: 'image/png' })];
    }
    if (got.length) {
      const lines = got.map((f) => {
        const id = files.next++;
        files.set(id, f);
        return `${id}\t${f.size}\t${f.type}\t${f.name.replace(/[\r\n]/g, ' ')}`;
      });
      return ['files', '0', ...lines].join('\n');
    }
    if (!text) return;
    return new TextEncoder().encode(text).length > MAX_BYTES ? 'too-large' : `text\n${text}`;
  }

  // On `document`, after the element handlers: one with `onpaste|prevent` took the paste.
  document.addEventListener(
    'paste',
    (e) => {
      const go = listeners.at(-1);
      if (!go || !e.clipboardData || e.defaultPrevented || takesText(e.composedPath()[0])) return;
      const data = read(e.clipboardData);
      if (data !== undefined) go(data);
    },
    { signal },
  );

  return (_k, go) => {
    listeners.push(go);
    return () => listeners.splice(listeners.indexOf(go), 1);
  };
}
