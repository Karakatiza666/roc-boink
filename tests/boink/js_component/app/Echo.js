// It shows the calls that it gets, and `glues` gives each instance to the test.
const show = (v) => JSON.stringify(v);

function Echo(node, props, send) {
  const log = [`start ${show(props)}`];
  const draw = () => (node.textContent = log.join('\n'));
  const glue = { node, log, send, label: props.label };
  (window.glues ??= []).push(glue);
  draw();
  return {
    update(next) {
      log.push(`update ${show(next)}`);
      draw();
    },
    destroy: () => log.push('destroy'),
  };
}

export default Echo;
