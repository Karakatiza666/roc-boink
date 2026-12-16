// locks.js: the web host of core `Io.exclusive!` (ST10; kinds 78 and 79 of docs/gpu/DESIGN.md 5.3).
// An add-on: runtime.js calls the page's importer, `await options.addons.locks()`, the first time a
// task takes a lock, then `locks(files, prefix)` (`prefix` the mount option `storagePrefix`), which
// returns the handler of the kinds: `(k, num, name, body, task, ac)` gives a promise of [status, text,
// body, num], never a rejection; `ac` is the task's AbortController.
//
//   78 take the lock `name` (Web Locks, `navigator.locks`, named under the prefix, so the apps of one
//       origin do not share names; a lock is shared by every tab and worker of the origin). It waits
//       until the lock is free; `ac.signal` is the task's cancel: a wait it aborts answers 2. 200 and
//       the hold's number in `num`; 6 when the task holds `name` already (a second request would
//       wait for the first for ever) or the page has no Web Locks. The hold goes to the task's
//       scope (`task.scopes`), which frees it at its end, so no lock outlives the task.
//   79 release the hold `num`: 200; 4 when there is none (released already, by the scope).
export function locks(_files, prefix) {
  const holds = new Map();
  let next = 1;
  return (k, num, name, _body, task, ac) => {
    if (k === 79) return Promise.resolve(holds.get(num)?.free() ? [200] : [4]);
    if ([...holds.values()].some((h) => h.task === task && h.name === name)) return Promise.resolve([6, 'exclusive: already held by this task']);
    return new Promise((done) => {
      const fail = (e) => done(e.name === 'AbortError' ? [2] : [6, String(e)]);
      try {
        navigator.locks.request(prefix + name, { signal: ac.signal }, () => new Promise((free) => {
          const id = next++;
          const hold = { name, task, free: () => holds.delete(id) && (free(), true) };
          holds.set(id, hold);
          task?.scopes.at(-1)?.conns.push(hold.free);
          done([200, '', , id]);
        })).catch(fail);
      } catch (e) {
        fail(e);
      }
    });
  };
}
