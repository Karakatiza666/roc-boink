export default (node, props) => {
  const update = ({ n }) => (node.textContent = `plain ${n}`);
  update(props);
  return { update };
};
