"""The loop over a list of mutants, and what one run means. The mutant runners use it, and the self test is
tests/mutant_test.py.

| Verdict | Meaning |
| --- | --- |
| killed | a test failed, and the mutant compiles |
| SURVIVED | all tests passed |
| TIMEOUT | the run did not end. It is a kill only with `endless`, when the start is 4 times faster than the limit |
| NO END (MEMORY) | the run took more than MUTANT_MEMORY_GB (6), as a loop does that appends to a list. It is a kill only with `endless`, when the start took 4 times less |
| COMPILE ERROR | the mutant has an error of the compiler, also when a test failed too. A constant that crashes at compile time is none: the code compiles and is wrong |
| COMPILER CRASH | the compiler crashed two times |
| NOT APPLIED | the old text is not there exactly once, or the new text is the same |
| NOT RUN | the tests fail with no mutant, so the mutant would prove nothing |
| NO RESULT | the output says none of these |

`--start` in the arguments of a runner: only the tests with no mutant."""
import collections, contextlib, os, re, signal, subprocess, sys, threading, time
from concurrent.futures import ThreadPoolExecutor

PASSED, FAILED, TIMEOUT = "SURVIVED", "killed", "TIMEOUT"
COMPILE, CRASH, NO_RESULT = "COMPILE ERROR", "COMPILER CRASH", "NO RESULT"
NOT_APPLIED, NOT_RUN, MEMORY = "NOT APPLIED", "NOT RUN", "NO END (MEMORY)"
VERDICTS = (FAILED, PASSED, COMPILE, TIMEOUT, MEMORY, CRASH, NOT_APPLIED, NOT_RUN, NO_RESULT)
START = "--start" in sys.argv
sys.argv = [a for a in sys.argv if a != "--start"]


# Bytes that all processes of one run may have together. The compiler reserves much more address space than it uses, so
# a limit of the address space would stop good runs.
MOST_MEMORY = float(os.environ.get("MUTANT_MEMORY_GB", 6)) * 2**30
PEAK = threading.local()


def processes():
    """(pid, parent, session, bytes in memory) of each process. Where /proc is missing, the group stands for the session."""
    found = []
    if os.path.isdir("/proc/self"):
        for pid in filter(str.isdigit, os.listdir("/proc")):
            with contextlib.suppress(OSError):
                with open(f"/proc/{pid}/stat", encoding="utf-8", errors="replace") as f:
                    fields = f.read().rpartition(")")[2].split()
                if fields[0] != "Z":
                    found.append((int(pid), int(fields[1]), int(fields[3]), int(fields[21]) * os.sysconf("SC_PAGE_SIZE")))
    else:
        for line in subprocess.run(["ps", "-A", "-o", "pid=,ppid=,pgid=,rss=,stat="], capture_output=True, text=True).stdout.splitlines():
            pid, parent, group, size, state = line.split()[:5]
            if "Z" not in state:
                found.append((int(pid), int(parent), int(group), int(size) * 1024))
    return found


def session(number):
    """(pid, bytes in memory) of each process of a session. `timeout` in a script makes its own group, not a session."""
    return [(pid, size) for pid, _, its, size in processes() if its == number]


def kill(number):
    # Again until nothing is left, because a shell can start a program after the first look.
    for _ in range(200):
        left = session(number)
        if not left:
            break
        for pid, _ in left:
            with contextlib.suppress(ProcessLookupError):
                os.kill(pid, signal.SIGKILL)
        time.sleep(0.01)


def ended(number, _):
    """A TERM signal, as from `timeout`, also ends the tests that run now."""
    for pid, parent, its, _ in processes():
        # Each run is the first process of its own session.
        if parent == os.getpid() and its == pid:
            kill(pid)
    os._exit(128 + number)


signal.signal(signal.SIGTERM, ended)


class NotApplied(Exception):
    pass


class OutOfMemory(Exception):
    pass


def edited(text, old, new, where=""):
    """The text with one edit that changes it."""
    if text.count(old) != 1:
        raise NotApplied(f"the old text is {text.count(old)} times in {where or 'the file'}: {old[:80]!r}")
    if old == new:
        raise NotApplied(f"the new text is the old one: {old[:80]!r}")
    return text.replace(old, new)


def edit_file(path, old, new):
    with open(path, encoding="utf-8") as f:
        text = edited(f.read(), old, new, os.path.basename(path))
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def run(cmd, limit, **options):
    """(code, output). The code is None when the run did not end: then all its processes are gone too."""
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", start_new_session=True, **options)
    end = time.monotonic() + limit
    try:
        while True:
            try:
                out = p.communicate(timeout=max(0, min(0.5, end - time.monotonic())))[0]
                return p.returncode, out
            except subprocess.TimeoutExpired:
                size = sum(size for _, size in session(p.pid))
                PEAK.bytes = max(getattr(PEAK, "bytes", 0), size)
                if size > MOST_MEMORY:
                    raise OutOfMemory(f"{size / 2**30:.1f} GB in memory: {' '.join(map(str, cmd))[:300]}") from None
                if time.monotonic() >= end:
                    kill(p.pid)
                    return None, p.communicate()[0]
    except BaseException:
        kill(p.pid)
        p.communicate()
        raise


def of_roc_test(code, out):
    """What `roc test` says. It runs the tests also when a part does not compile, so a failed test is not enough."""
    if code is None:
        return TIMEOUT
    if "in the Roc compiler" in out:
        return CRASH
    counts = re.findall(r"^Ran \d+ tests? in .*:\n +(\d+) passed\n +(\d+) failed\n +(\d+) compiler errors?$", out, re.M)
    errors = re.search(r"^Compilation failed with (\d+) error", out, re.M)
    crashes = len(re.findall(r"^── ✗ compile time crash ", out, re.M))
    if (errors and int(errors[1]) > crashes) or (counts and counts[-1][2] != "0"):
        return COMPILE
    if crashes or (counts and counts[-1][1] != "0"):
        return FAILED
    if code in (0, 2) and re.search(r"^All \([1-9]\d*\) tests? passed", out, re.M):
        return PASSED
    return NO_RESULT


def of_zig_test(code, out):
    """What `zig test` says. Only a test program that ran has the line about its command."""
    if code is None:
        return TIMEOUT
    if code == 0:
        return PASSED if re.search(r"^All [1-9]\d* tests passed|^[1-9]\d* passed; \d+ skipped; 0 failed", out, re.M) else NO_RESULT
    return FAILED if re.search(r"^error: the following test command (failed|terminated|crashed)", out, re.M) else COMPILE


def roc_test(cmd, limit, **options):
    """(verdict, output) of `roc test`. After a crash of the compiler it runs again with one job (roc-lang/roc#14541)."""
    code, out = run(cmd, limit, **options)
    if of_roc_test(code, out) == CRASH:
        code, out = run([*cmd, "--jobs=1"] if not any(a in ("-j1", "--jobs=1") for a in cmd) else cmd, limit, **options)
    return of_roc_test(code, out), out


def zig_test(cmd, limit, **options):
    code, out = run(cmd, limit, **options)
    return of_zig_test(code, out), out


def check(title, mutants, test, name=lambda m: m[0], start=lambda m: "", jobs=1, limit=0, endless=False):
    """Runs a list and gives the exit code. `test(mutant, start)` gives (verdict, output) and can raise NotApplied.
    `start(mutant)`: which tests it needs. They run first with the mutant None, and must pass."""
    began, seconds, memory, red, counts = time.time(), {}, {}, {}, collections.defaultdict(collections.Counter)

    def one(mutant, key):
        at, PEAK.bytes = time.time(), 0
        try:
            verdict, out = test(mutant, key)
        except NotApplied as e:
            verdict, out = NOT_APPLIED, str(e)
        except OutOfMemory as e:
            verdict, out = MEMORY, str(e)
        return verdict, out, time.time() - at, PEAK.bytes

    mutants = list(mutants)
    keys = list(dict.fromkeys(start(m) for m in mutants))
    with ThreadPoolExecutor(jobs) as pool:
        for key, (verdict, out, took, peak) in zip(keys, pool.map(lambda k: one(None, k), keys)):
            seconds[key], memory[key] = took, peak
            if verdict != PASSED:
                red[key] = verdict
                print(f"RED START     {title} {key}: {'a test fails' if verdict == FAILED else verdict} with no mutant\n{out[-3000:]}", flush=True)
            elif START:
                print(f"green start   {title} {key} ({took:.0f} s, {peak / 2**30:.1f} GB)", flush=True)
        if START:
            print(f"starts of {title}: {len(keys) - len(red)} of {len(keys)} green", flush=True)
            return 1 if red or not keys else 0
        good = 0
        for m, (verdict, out, *_) in zip(mutants, pool.map(lambda m: (NOT_RUN, "") if start(m) in red else one(m, start(m)), mutants)):
            key = start(m)
            far = {TIMEOUT: seconds[key] < limit / 4, MEMORY: memory[key] < MOST_MEMORY / 4}
            fine = verdict == FAILED or (endless and far.get(verdict, False))
            good += fine
            counts[key][verdict] += 1
            print(f"{verdict:15} {name(m)}{'' if fine or not out else ' | ' + out[-1500:]}", flush=True)
    if len(keys) > 1:
        print("| Tests | Mutants | " + " | ".join(VERDICTS) + " |\n| --- | " + "--- | " * (len(VERDICTS) + 1), flush=True)
        for key in keys:
            print(f"| {key} | {sum(counts[key].values())} | " + " | ".join(str(counts[key][v]) for v in VERDICTS) + " |")
    total = sum(counts.values(), collections.Counter())
    rest = ", ".join(f"{total[v]} {v}" for v in VERDICTS[1:] if total[v])
    print(f"mutants of {title}: {good} of {len(mutants)} killed{', ' + rest if rest else ''} in {time.time() - began:.1f} s", flush=True)
    return 0 if mutants and good == len(mutants) else 1
