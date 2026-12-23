// A browser that blocks site data, for the web specs (docs/BOINK_SPECS.md 6.23). Test-only:
// serve.mjs puts it in the page, before any other script, only when the page URL has
// `blocked-storage` (both areas) or `blocked-storage=local` or `=session` (that area). Then a
// read of the property throws SecurityError. `pageScripts['other-tab']` writes the key in each
// area that is not blocked and sends the `storage` event that another tab would send.
(() => {
  const only = new URLSearchParams(location.search).get('blocked-storage');
  const free = [];
  for (const [area, key, name] of [['local', 'a', 'localStorage'], ['session', 'b', 'sessionStorage']]) {
    if (only && only !== area) free.push([window[name], key]);
    else
      Object.defineProperty(window, name, {
        get() {
          throw new DOMException('Access is denied for this document.', 'SecurityError');
        },
      });
  }
  window.testBlockedStorage = true;
  window.pageScripts = {
    'other-tab': () => {
      const prefix = new URL('app.wasm', location.href).pathname + ':';
      for (const [s, key] of free) {
        s.setItem(prefix + key, 'other');
        dispatchEvent(new StorageEvent('storage', { key: prefix + key, newValue: 'other', storageArea: s }));
      }
    },
  };
})();
