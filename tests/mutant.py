"""The loop over a list of mutants, and what one run means. The mutant runners use it, and the self test is
tests/mutant_test.py.

| Verdict | Meaning |
| --- | --- |
| killed | a test failed, and the mutant compiles |
| SURVIVED | all tests passed |
| TIMEOUT | the run did not end. It counts as good only with `endless`, when the start is 4 times faster than the limit |
| COMPILE ERROR | the mutant has an error of the compiler, also when a test failed too |
| COMPILER CRASH | the compiler crashed two times |
| NOT APPLIED | the old text is not there exactly once, or the new text is the same |
| NOT RUN | the tests fail with no mutant, so the mutant would prove nothing |
| NO RESULT | the output says none of these |

`--start` in the arguments of a runner: only the tests with no mutant."""
import collections, contextlib, os, re, signal, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

PASSED, FAILED, TIMEOUT = "SURVIVED", "killed", "TIMEOUT"
COMPILE, CRASH, NO_RESULT = "COMPILE ERROR", "COMPILER CRASH", "NO RESULT"
NOT_APPLIED, NOT_RUN = "NOT APPLIED", "NOT RUN"
VERDICTS = (FAILED, PASSED, COMPILE, TIMEOUT, CRASH, NOT_APPLIED, NOT_RUN, NO_RESULT)
START = "--start" in sys.argv
sys.argv = [a for a in sys.argv if a != "--start"]


RUNNING = set()


def ended(number, _):
    """A TERM signal, as from `timeout`, also ends the tests that run now."""
    for p in list(RUNNING):
        with contextlib.suppress(ProcessLookupError):
            os.killpg(p.pid, signal.SIGKILL)
    os._exit(128 + number)


signal.signal(signal.SIGTERM, ended)


class NotApplied(Exception):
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
    RUNNING.add(p)
    try:
        out = p.communicate(timeout=limit)[0]
        return p.returncode, out
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        return None, p.communicate()[0]
    except BaseException:
        os.killpg(p.pid, signal.SIGKILL)
        raise
    finally:
        RUNNING.discard(p)


def of_roc_test(code, out):
    """What `roc test` says. It runs the tests also when a part does not compile, so a failed test is not enough."""
    if code is None:
        return TIMEOUT
    if "in the Roc compiler" in out:
        return CRASH
    counts = re.findall(r"^Ran \d+ tests? in .*:\n +(\d+) passed\n +(\d+) failed\n +(\d+) compiler errors?$", out, re.M)
    if re.search(r"^Compilation failed with \d+ error", out, re.M) or (counts and counts[-1][2] != "0"):
        return COMPILE
    if counts and counts[-1][1] != "0":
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
    began, seconds, red, counts = time.time(), {}, {}, collections.defaultdict(collections.Counter)

    def one(mutant, key):
        at = time.time()
        try:
            verdict, out = test(mutant, key)
        except NotApplied as e:
            verdict, out = NOT_APPLIED, str(e)
        return verdict, out, time.time() - at

    mutants = list(mutants)
    keys = list(dict.fromkeys(start(m) for m in mutants))
    with ThreadPoolExecutor(jobs) as pool:
        for key, (verdict, out, took) in zip(keys, pool.map(lambda k: one(None, k), keys)):
            seconds[key] = took
            if verdict != PASSED:
                red[key] = verdict
                print(f"RED START     {title} {key}: {'a test fails' if verdict == FAILED else verdict} with no mutant\n{out[-3000:]}", flush=True)
            elif START:
                print(f"green start   {title} {key} ({took:.0f} s)", flush=True)
        if START:
            print(f"starts of {title}: {len(keys) - len(red)} of {len(keys)} green", flush=True)
            return 1 if red or not keys else 0
        good = 0
        for m, (verdict, out, _) in zip(mutants, pool.map(lambda m: (NOT_RUN, "", 0) if start(m) in red else one(m, start(m)), mutants)):
            key = start(m)
            fine = verdict == FAILED or (verdict == TIMEOUT and endless and seconds[key] < limit / 4)
            good += fine
            counts[key][verdict] += 1
            print(f"{verdict:13} {name(m)}{'' if fine or not out else ' | ' + out[-1500:]}", flush=True)
    if len(keys) > 1:
        print("| Tests | Mutants | " + " | ".join(VERDICTS) + " |\n| --- | " + "--- | " * (len(VERDICTS) + 1), flush=True)
        for key in keys:
            print(f"| {key} | {sum(counts[key].values())} | " + " | ".join(str(counts[key][v]) for v in VERDICTS) + " |")
    total = sum(counts.values(), collections.Counter())
    rest = ", ".join(f"{total[v]} {v}" for v in VERDICTS[1:] if total[v])
    print(f"mutants of {title}: {total[FAILED]} of {len(mutants)} killed{', ' + rest if rest else ''} in {time.time() - began:.1f} s", flush=True)
    return 0 if mutants and good == len(mutants) else 1
