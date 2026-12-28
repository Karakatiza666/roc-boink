let made = 0;

// The number tells whether two components share this module.
export const lines = (node, props) => {
  const id = ++made;
  const update = ({ n }) => (node.textContent = `lines ${n} of ${id}`);
  update(props);
  return { update };
};
