// The environment of every browser a script or test of this repo starts with Playwright
// from node (HD3): the caller's, without DISPLAY, WAYLAND_DISPLAY, DBUS_SESSION_BUS_ADDRESS,
// XAUTHORITY and SSH_AUTH_SOCK. The browser is headless and needs none of them; with them, it
// could reach the caller's desktop, session bus, X cookie and SSH agent. Pass it as
// `chromium.launch({ env: browserEnv() })`. The Roc tests that launch through roc-playwright
// drop the same names from the driver's environment (tests/e2e/Browser.roc and the other
// launch sites; tests/browser-env/run.sh checks them all).
export const DROPPED = ['DISPLAY', 'WAYLAND_DISPLAY', 'DBUS_SESSION_BUS_ADDRESS', 'XAUTHORITY', 'SSH_AUTH_SOCK'];

export function browserEnv(env = process.env) {
  const out = { ...env };
  for (const name of DROPPED) delete out[name];
  return out;
}
