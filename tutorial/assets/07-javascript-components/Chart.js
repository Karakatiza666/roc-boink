// A bar chart on a canvas. Boink calls this function for each <Chart> in the page.
export default (node, props, send) => {
	const canvas = document.createElement('canvas');
	canvas.style.width = '100%';
	node.append(canvas);

	const draw = () => {
		const { minutes, picked } = props;
		canvas.width = node.clientWidth;
		canvas.height = 100;
		const pen = canvas.getContext('2d');
		const step = canvas.width / minutes.length;
		minutes.forEach((value, i) => {
			pen.fillStyle = picked.Bar === i ? 'darkorange' : 'steelblue';
			pen.fillRect(i * step, canvas.height - value, step - 4, value);
		});
		canvas.setAttribute('aria-label', `Minutes: ${minutes.join(', ')}`);
	};

	canvas.addEventListener('click', (event) => {
		const part = event.offsetX / canvas.clientWidth;
		const i = Math.floor(part * props.minutes.length);
		send({ picked: { Bar: i } });
	});

	// Draws at the start, and again when the width of the chart changes.
	const sizes = new ResizeObserver(draw);
	sizes.observe(node);

	return {
		update: (next) => {
			props = next;
			draw();
		},
		destroy: () => sizes.disconnect(),
	};
};
