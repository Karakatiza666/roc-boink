// observe.js: the web host of the element observers, `onsize` and `onvisible` (web-apis 3.6). An
// add-on: runtime.js calls the page's importer, `await options.addons.observe()`, at the first ON
// op of `size` or `visible`, then `observe(api)` with the signal of the app instance's end and the
// runtime's `handle` (runs the handler). It gives the hooks `watch` and `sweep`.
//
// - `size`: "WIDTH HEIGHT" of the border box in CSS px (`Html.size_data`), when the element is
//   first observed and after each change.
// - `visible`: "true" when a part of the element is in the viewport, else "false".
// - A removed element or one of a leaving block gets no event.
export function observe({ signal, handle }) {
  // One callback holds many elements, and a handler of one can remove another.
  const send = (n, type, data) => n.isConnected && handle(null, type, n, [n], false, data);
  const observers = {
    size: new ResizeObserver((entries) => {
      for (const e of entries) {
        // The box sizes are logical: of a vertical writing mode, inline is the height.
        const { inlineSize: inline, blockSize: block } = e.borderBoxSize[0];
        const vertical = !getComputedStyle(e.target).writingMode.startsWith('h');
        send(e.target, 'size', vertical ? `${block} ${inline}` : `${inline} ${block}`);
      }
    }),
    visible: new IntersectionObserver((entries) => {
      for (const e of entries) send(e.target, 'visible', String(e.isIntersecting));
    }),
  };
  const watched = new Set();
  const all = Object.values(observers);
  signal.addEventListener('abort', () => all.forEach((o) => o.disconnect()));
  let sweeping = false;
  return {
    watch(n, type) {
      watched.add(n);
      observers[type].observe(n, { box: 'border-box' });
    },
    // After elements were removed: stop observing them, once after the update.
    sweep() {
      if (sweeping) return;
      sweeping = true;
      queueMicrotask(() => {
        sweeping = false;
        for (const n of watched) {
          if (n.isConnected) continue;
          watched.delete(n);
          for (const o of all) o.unobserve(n);
        }
      });
    },
  };
}
