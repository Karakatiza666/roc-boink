// CSS M2: examples/dvui/tailwind_l3/todos.html (todos.roc's class strings, the same tw.css)
// in headless Chromium at the window's size, light and dark, with the pointer over the
// first row: the web half of the by-eye comparison with the desktop window's screenshots.
//   PLAYWRIGHT_BROWSERS_PATH=tools/ms-playwright node tests/dvui/window/tw-web.mjs OUT_DIR
import { chromium } from '../../../tools/playwright/node_modules/playwright/index.mjs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import path from 'node:path';
import { browserEnv } from '../../../scripts/browser-env.mjs';

const here = path.dirname(fileURLToPath(import.meta.url));
const page_url = pathToFileURL(path.join(here, '../../../examples/dvui/tailwind_l3/todos.html')).href;
const out = process.argv[2];
const browser = await chromium.launch({ env: browserEnv() });
try {
	const page = await browser.newPage({ viewport: { width: 480, height: 640 } });
	await page.goto(page_url);
	await page.screenshot({ path: path.join(out, 'todos-tw-web-light.png') });
	await page.hover('div.group >> nth=0');
	await page.screenshot({ path: path.join(out, 'todos-tw-web-hover.png') });
	await page.mouse.move(470, 630);
	await page.evaluate(() => document.documentElement.classList.add('dark'));
	await page.screenshot({ path: path.join(out, 'todos-tw-web-dark.png') });
	console.log(`[window] todos-tw web: screenshots todos-tw-web-{light,hover,dark}.png in ${out}`);
} finally {
	await browser.close();
}
