# Times 5 starts of `boink dev` to its URL line (run.sh). Each start ends by itself
# (--max-seconds=1, after its first build), so no roc process stays behind.
# Usage: python3 -I time.py BOINK ROC WORK
import os, re, statistics, subprocess, sys, threading, time

boink, roc, work = sys.argv[1:]
app = os.path.join(work, "todomvc", "app.roc")
times = []
for n in range(1, 6):
    log = []
    start = time.monotonic()
    p = subprocess.Popen([boink, "dev", "--roc=" + roc, "--port=0", "--max-seconds=1", app], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    limit = threading.Timer(300, p.kill)
    limit.start()
    at = None
    for line in p.stderr:
        if at is None and re.match(rb"boink dev: http://127\.0\.0\.1:\d+/ ", line):
            at = (time.monotonic() - start) * 1000
        log.append(line)
    code = p.wait()
    limit.cancel()
    text = b"".join(log).decode("utf-8", "replace")
    if at is None or code != 0 or "build 1 ok" not in text:
        print(f"FAIL dev_start: start {n}: exit {code}, URL line {'seen' if at is not None else 'not seen'}\n{text[-3000:]}")
        sys.exit(1)
    times.append(at)
median = statistics.median(times)
shown = ", ".join(f"{t:.1f}" for t in times)
ok = median < 300
print(f"{'PASS' if ok else 'FAIL'} dev_start: median {median:.1f} ms to the URL line, limit 300 ms (starts: {shown} ms)")
sys.exit(0 if ok else 1)
