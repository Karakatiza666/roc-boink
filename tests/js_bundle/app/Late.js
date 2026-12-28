import bare from 'bare';
import './lib/late.css';

export default (node, { n }) => {
  node.textContent = bare(n);
};
