// saves.js: core Saves on the web (packages/core/Saves.roc has the wire). `boink build` puts it in a
// site only for an app whose wasm holds "boink:core.Saves" (zig/boink/src/site.zig). runtime.js
// loads it at the first kind 159.
//
// `saves(files, prefix, root, module, signal, addon, streams)` gives the handler
// `(k, num, text, body, task, ac)`: a promise of [status, text, body, num]. `prefix` keeps the names
// of two apps of one origin apart, as for `Stored`: each prefix has its own IndexedDB database.
//
// - A write or remove is one transaction over both stores, so it happens whole or not at all, also
//   with a second tab, a full quota or a tab that closes. It answers 200 only after the browser
//   committed it to disk (`durability: 'strict'`).
// - `ac` is not used. A write or remove that was asked for goes on when its task is canceled (the
//   runtime answers 2 at once), and the calls of one page take effect in their order.
// - A browser without IndexedDB, or one that blocks it (site data off, some private modes), answers
//   3. A private window that has IndexedDB works, and the browser drops the data with the window.
// - The browser may evict the data when the disk runs low, unless the app asked to keep it
//   (`Stored`'s durable storage).

const BAD_NAME = 'core.Saves: a name is 1 to 100 characters, without a slash, backslash, tab or line break';
const NAME = /^[^/\\\t\r\n]{1,100}$/u;

// Names in the order of their code points, which is the order of their UTF-8 bytes. IndexedDB
// orders by UTF-16 units, which differs above U+D7FF.
function compareNames(a, b) {
  const x = Array.from(a);
  const y = Array.from(b);
  let i = 0;
  while (i < x.length && x[i] === y[i]) i++;
  return (x[i]?.codePointAt(0) ?? -1) - (y[i]?.codePointAt(0) ?? -1);
}

export function saves(_files, prefix) {
  // The promise of the open database. Dropped when the connection is lost, so the next call opens.
  let opened;

  function open() {
    opened ??= new Promise((done, fail) => {
      // A browser without IndexedDB, or one that blocks site data, throws here or in `onerror`.
      const unsupported = (e) => fail(new DOMException(e?.message ?? String(e), 'NotSupportedError'));
      let request;
      try {
        request = indexedDB.open(`boink.saves ${prefix}`, 1);
      } catch (e) {
        return unsupported(e);
      }
      request.onupgradeneeded = () => {
        // `values`: name to bytes. `entries`: name to [byte count, time of the write], so that a
        // list does not read the values.
        request.result.createObjectStore('values');
        request.result.createObjectStore('entries');
      };
      request.onsuccess = () => {
        const db = request.result;
        const drop = () => ((opened = undefined), db.close());
        db.onversionchange = drop;
        db.onclose = drop;
        done(db);
      };
      request.onerror = () => {
        const e = request.error;
        if (e.name === 'SecurityError' || e.name === 'InvalidStateError') unsupported(e);
        else fail(e);
      };
    }).catch((e) => {
      opened = undefined;
      throw e;
    });
    return opened;
  }

  // Run `requests(values, entries)` in one transaction. It returns a function that gives the result
  // once the transaction committed.
  async function transact(mode, requests) {
    const db = await open();
    let tx;
    try {
      tx = db.transaction(['values', 'entries'], mode, { durability: 'strict' });
    } catch (e) {
      opened = undefined;
      throw e;
    }
    return new Promise((done, fail) => {
      let result;
      tx.oncomplete = () => done(result());
      tx.onabort = () => fail(tx.error ?? new DOMException('the transaction was aborted', 'AbortError'));
      try {
        result = requests(tx.objectStore('values'), tx.objectStore('entries'));
        // Commit a write at once, so that a tab that closes does not wait for the events of the
        // requests. Do not commit a read: Chromium keeps a large value in a file, and a read that
        // is committed early completes before its result is there.
        if (mode === 'readwrite') tx.commit();
      } catch (e) {
        // The requests made before the throw must not commit.
        tx.abort();
        fail(e);
      }
    });
  }

  const calls = [
    (name) =>
      transact('readonly', (values) => {
        const get = values.get(name);
        return () => (get.result === undefined ? [7] : [200, '', get.result]);
      }),
    (name, body) =>
      transact('readwrite', (values, entries) => {
        values.put(body, name);
        entries.put([body.length, Date.now()], name);
        return () => [200];
      }),
    (name) =>
      transact('readwrite', (values, entries) => {
        const found = entries.count(name);
        values.delete(name);
        entries.delete(name);
        return () => [found.result ? 200 : 7];
      }),
    () =>
      transact('readonly', (_values, entries) => {
        const names = entries.getAllKeys();
        const rows = entries.getAll();
        return () => {
          const lines = names.result.map((name, i) => [name, ...rows.result[i]]);
          lines.sort((a, b) => compareNames(a[0], b[0]));
          return [200, lines.map((line) => line.join('\t')).join('\n')];
        };
      }),
  ];

  return async (k, num, text, body) => {
    if (k !== 159) return [3, `core.Saves: no kind ${k}`];
    // `NAME TAB mark`. NAME is empty for a list.
    const name = text.slice(0, text.lastIndexOf('\t'));
    const call = calls[num];
    if (!call) return [3, `core.Saves: no call ${num}`];
    if (num !== 3 && !NAME.test(name)) return [6, BAD_NAME];
    try {
      return await call(name, body);
    } catch (e) {
      if (e.name === 'NotSupportedError') return [3, `core.Saves: the browser gives no storage: ${e.message}`];
      console.error(`boink: saves: ${e.name}: ${e.message}`);
      return [e.name === 'QuotaExceededError' ? 8 : 6, `${e.name}: ${e.message}`];
    }
  };
}
