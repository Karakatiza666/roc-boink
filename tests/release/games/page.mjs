// A page of headless Chromium that can show a game with WebGPU (SwiftShader).
import { browserEnv } from '../../../scripts/browser-env.mjs';
import { present } from '../../e2e/gpu_present.mjs';
import { chromium } from '../../../tools/playwright/node_modules/playwright/index.mjs';

// `errors`: the errors of the page. `text(want)`: true when the page shows the text in `wait_ms`.
export async function gamePage(wait_ms) {
  const browser = await chromium.launch({ args: ['--enable-unsafe-webgpu'], env: browserEnv() });
  const page = await browser.newPage({ viewport: { width: 640, height: 480 } });
  const errors = [];
  page.on('pageerror', (e) => errors.push(e.message));
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  // SwiftShader is slower than the frames, and a long queue of frames loses the device: a frame waits
  // for the one before it.
  await page.addInitScript(present);
  await page.addInitScript(() => {
    const ask = GPUAdapter.prototype.requestDevice;
    let device;
    GPUAdapter.prototype.requestDevice = async function (options) {
      return (device = await ask.call(this, options));
    };
    const next = window.requestAnimationFrame.bind(window);
    window.requestAnimationFrame = (frame) => next(async () => {
      await device?.queue.onSubmittedWorkDone();
      frame(performance.now());
    });
  });
  const text = (want) => page.waitForFunction((t) => document.body.innerText.includes(t), want, { timeout: wait_ms }).then(() => true, () => false);
  return { browser, page, errors, text };
}
