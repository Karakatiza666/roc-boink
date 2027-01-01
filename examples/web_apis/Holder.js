// The JS component of the case js-component-handle: it gives Roc a handle of a counter at 10.
export default (node, _props, send, fx) => {
  const counter = fx.own({ count: 10 }, (c) => (globalThis.fx_log ??= []).push(`component freed ${c.count}`));
  send({ ready: counter });
  return {};
};
