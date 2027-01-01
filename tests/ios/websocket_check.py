#!/usr/bin/env python3
"""`pf.WebSocket` in the booted simulator, for the section ios-live of the Mac job (macos.yml).

    python3 -I tests/ios/websocket_check.py APP_ID OUT_DIR

The app is tests/android/socket_tpl built for iOS, installed. The servers are those of tests/android/websocket.py, on the ports
that the app names. The probe of Live/Probe.swift presses the buttons and waits for the texts. At a step `mark` this script does
something to the connection.
"""
import importlib.util
import os
import socket
import struct
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("websocket", os.path.join(HERE, "../android/websocket.py"))
websocket = importlib.util.module_from_spec(spec)
spec.loader.exec_module(websocket)

OPEN = ["press Open", "until open 'chat'"]
STEPS = [
    *OPEN, "press Text", "until text hello", "press Bytes", "until sum 490000", "press Amount", "until waits 0",
    "press Bad close", "until invalid close: 1005", "press Close", "until closed 4000 'done' by this end",
    *OPEN, "press Stop", "mark stopped",
    *OPEN, "mark close", "until closed 4001 'bye' by the server",
    *OPEN, "mark break", "until closed 1006 '' by the line",
    "press TLS", "press Open", "until network: ",
]


def act(name, ws, bad):
    if name == "close":
        ws.send(8, struct.pack(">H", 4001) + b"bye")
    elif name == "break":
        ws.conn.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
        ws.conn.shutdown(socket.SHUT_RDWR)
    elif name == "stopped":
        said = []
        while not ws.said.empty():
            said.append(ws.said.get())
        want = [(1, b"hello"), (2, bytes([7]) * 70_000), (8, struct.pack(">H", 4000) + b"done"), "gone", (8, struct.pack(">H", 1001)), "gone"]
        if said != want:
            bad.append("the server heard " + str([x if x == "gone" else (x[0], x[1][:20]) for x in said]))


def main():
    if len(sys.argv) != 3:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        return 2
    app, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    ws = websocket.Server(port=websocket.PORTS["ws"])
    wss = websocket.Server(websocket.certificate(), port=websocket.PORTS["wss"])
    console = os.path.join(out, "websocket.txt")
    bad = []
    env = dict(os.environ, SIMCTL_CHILD_BOINK_IOS_PROBE="nav:" + ",".join(STEPS))
    with open(console, "w") as f:
        p = subprocess.Popen(["xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", "booted", app], stdout=f, stderr=f, env=env)
        try:
            marks = [s[5:] for s in STEPS if s.startswith("mark ")]
            end = time.time() + 240
            while time.time() < end:
                text = open(console, errors="replace").read()
                # The line at 1.1 s after the step.
                if marks and any(f"ios nav {k} mark {marks[0]}:" in text for k in range(len(STEPS) + 1)):
                    act(marks.pop(0), ws, bad)
                if "ios nav done" in text:
                    break
                time.sleep(0.2)
            subprocess.run(["xcrun", "simctl", "io", "booted", "screenshot", os.path.join(out, "websocket.png")], timeout=120, check=False)
        finally:
            subprocess.run(["xcrun", "simctl", "terminate", "booted", app], timeout=120, check=False)
            try:
                p.wait(timeout=60)
            except subprocess.TimeoutExpired:
                p.kill()
            ws.close()
            wss.close()
    lines = [ln for ln in open(console, errors="replace").read().replace("\r", "").splitlines() if "ios nav" in ln or "boink-ios:" in ln]
    print("\n".join(lines))
    if "[host] ios nav done" not in lines:
        bad.append("no '[host] ios nav done'")
    bad += [ln for ln in lines if "not done" in ln or "boink-ios:" in ln]
    if hasattr(wss, "head"):
        bad.append("the certificate that nobody trusts was taken")
    for b in bad:
        print("[ios-websocket] FAIL: " + b)
    if not bad:
        print("[ios-websocket] PASS: messages, the four ends of a connection, and wss with a bad certificate")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
