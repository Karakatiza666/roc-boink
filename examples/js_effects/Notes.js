// The JS of Notes.roc: IndexedDB, and a BroadcastChannel to tell the other tabs of a save.
export function open({ name, version }, fx) {
  return new Promise((ok, no) => {
    const r = indexedDB.open(name, version);
    r.onupgradeneeded = () => r.result.createObjectStore('notes', { keyPath: 'id' });
    r.onblocked = () => no(fx.fail('Blocked'));
    r.onerror = () => no(fx.fail({ Failed: String(r.error) }));
    r.onsuccess = () => ok(fx.own(r.result, (db) => db.close()));
  });
}

const done = (t, fx) => new Promise((ok, no) => {
  t.oncomplete = () => ok();
  t.onerror = () => no(t.error?.name === 'QuotaExceededError' ? fx.fail('Quota') : t.error);
});

export async function put({ db, note }, fx) {
  const t = db.transaction('notes', 'readwrite');
  t.objectStore('notes').put(note);
  await done(t, fx);
  new BroadcastChannel(`notes:${db.name}`).postMessage(note.id);
}

export function all({ db }) {
  return new Promise((ok, no) => {
    const r = db.transaction('notes').objectStore('notes').getAll();
    r.onsuccess = () => ok(r.result);
    r.onerror = () => no(r.error);
  });
}

export function changes({ name }, fx) {
  const ch = new BroadcastChannel(`notes:${name}`);
  ch.onmessage = (e) => fx.emit(String(e.data));
  return () => ch.close();
}
