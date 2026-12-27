export default function (node, { n }, send) {
  window.thrower = send;
  node.textContent = `n ${n}`;
  return {
    update({ n }) {
      if (n === 2) throw new Error('two');
      node.textContent = `n ${n}`;
    },
    destroy: () => (window.thrown = 'destroyed'),
  };
}
