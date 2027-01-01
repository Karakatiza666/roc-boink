#!/usr/bin/env python3
"""The table of the jobs of a macOS run, and its verdict (the job `summary` of .github/workflows/macos.yml).

  scripts/macos-summary.py JOBS.json SELECT.json [--annotations]
  scripts/macos-summary.py --self-test

JOBS.json is the output of `gh api --paginate repos/R/actions/runs/ID/jobs` (one JSON object per page, or one
object); SELECT.json is `toJSON(needs.select.outputs)`: what ci/macos-jobs selected. The table goes to stdout;
the exit status is 1 when a job failed. A job counts as failed when it
  - failed, or was cancelled with steps run (a timeout) or with none (it never got a runner: "The job was not
    acquired by Runner of type hosted"), or has no conclusion (it never ended);
  - was selected and did not run: it is skipped, or it is not in the run at all.
A job that was not selected and is skipped does not count. A capacity cancel is therefore red here, and a
rerun of the failed jobs turns it green; it is not a test result, but it is a job that did not check anything.
`--annotations` adds the count of warnings of each job (gh api; GITHUB_REPOSITORY, GH_TOKEN).

--self-test: crafted runs (the verdicts above) and the structure of the workflow: summary needs every other
job, and every job's selection is known here (PyYAML, as scripts/macos-artifacts-check.py).
"""
import json
import os
import re
import subprocess
import sys
import tempfile

# The jobs that select does not choose, and the job that makes the table.
ALWAYS = {"select"}
SELF = "summary"
FALSE = ("", "false", "[]")


def selected(name, out, rule):
    """Whether select chose the job `name`: one of the outputs of its rule is not false or `[]`."""
    if name in ALWAYS:
        return True
    return any(str(out.get(k, "")) not in FALSE for k in rule[name])


# Job -> the outputs of select that choose it, as the `if` of the job in the workflow says
# (the self-test compares them).
RULES = {
    "engine": ["engine"], "check": ["check"], "typecheck": ["typecheck"], "host": ["host"], "probe": ["probe"],
    "stubprobe": ["stubprobe"], "boinktool": ["boinktool"], "apps": ["apps", "checks"], "specs": ["specs", "bundles"], "lives": ["lives"],
    "timings": ["timings"], "releases": ["releases", "shots"], "outside": ["outside"], "safari": ["safari"],
    "axprobe": ["axprobe"], "boink-test": ["boink_test"], "keysprobe": ["keysprobe"], "release-bundle": ["release_bundle"],
    "boink-macos-archive": ["release_bundle"], "macrepro": ["macrepro"], "devmode": ["devmode"], "gpu": ["gpu"], "media": ["media"], "games": ["games"],
    "plugin-pages": ["plugin"], "plugin": ["plugin"],
}


def read_jobs(text):
    """The jobs of the pages of `gh api --paginate`: one JSON object a page."""
    dec, i, jobs = json.JSONDecoder(), 0, []
    while i < len(text):
        if text[i].isspace():
            i += 1
            continue
        obj, i = dec.raw_decode(text, i)
        jobs += obj["jobs"]
    return jobs


def warnings(job):
    """A job's id is its check run's id. "?" when the annotations cannot be read."""
    try:
        out = subprocess.run(["gh", "api", "--paginate", "repos/%s/check-runs/%d/annotations?per_page=100" % (os.environ["GITHUB_REPOSITORY"], job["id"]),
                              "--jq", ".[].annotation_level"], capture_output=True, text=True, timeout=30, check=True).stdout
        return str(out.split().count("warning"))
    except (OSError, KeyError, subprocess.SubprocessError):
        return "?"


def judge(jobs, out, annotations=False):
    """(rows, failed): the table rows `| job | result | steps run | warnings |` and the count of failed jobs."""
    rows, failed, seen = [], 0, set()
    for j in sorted(jobs, key=lambda j: j["name"]):
        base = j["name"].split(" (")[0]
        if base == SELF:
            continue
        seen.add(base)
        ran = [s for s in j.get("steps", []) if s.get("conclusion") not in (None, "skipped")]
        c = j.get("conclusion")
        want = selected(base, out, RULES) if base in RULES or base in ALWAYS else True
        bad = True
        if c == "success":
            word, bad = "passed", False
        elif c == "failure":
            word = "failed"
        elif c == "skipped":
            word, bad = ("SKIPPED but selected", True) if want else ("skipped", False)
        elif c == "cancelled" and not ran:
            word = "no runner (cancelled with no step run)"
        elif c == "cancelled":
            word = "cancelled or timed out"
        elif c is None:
            word = "never ended (no conclusion)"
        else:
            word = str(c)
        failed += bad
        rows.append("| %s | %s | %d | %s |" % (j["name"], word, len(ran), warnings(j) if annotations and ran else "0"))
    # A selected job that is not in the run at all.
    for name in sorted(RULES):
        if name not in seen and selected(name, out, RULES):
            failed += 1
            rows.append("| %s | MISSING (selected, not in the run) | 0 | 0 |" % name)
    return rows, failed


def table(jobs, out, annotations=False):
    rows, failed = judge(jobs, out, annotations)
    text = "## Jobs\n\n| job | result | steps run | warnings |\n|---|---|---|---|\n" + "\n".join(rows) + "\n\n%d failed.\n" % failed
    return text, failed


# --- the self-test ---

def _job(name, conclusion, steps=1):
    return {"id": 1, "name": name, "conclusion": conclusion,
            "steps": [{"conclusion": "success" if conclusion == "success" else "failure"}] * steps}


def _all(**over):
    """Every job of a full list: passed, but `probe`, `axprobe`, `stubprobe`, `boinktool`, `devmode`, `gpu`, `media` and `games` (not selected), skipped."""
    jobs = {n: _job(n, "success") for n in ("select", "engine", "check", "typecheck", "host", "apps (macos-15)", "specs (macos-15)", "timings",
                                            "lives", "releases (macos-15)", "release-bundle", "boink-macos-archive", "keysprobe", "outside", "safari")}
    for n in ("probe", "axprobe", "stubprobe", "boinktool", "devmode", "gpu", "media", "games"):
        jobs[n] = _job(n, "skipped", 0)
    jobs.update(over)
    return list(jobs.values())


SELECT = {k: "true" for k in ("engine", "check", "typecheck", "host", "outside", "safari", "keysprobe", "release_bundle", "timings")}
SELECT.update({"probe": "false", "stubprobe": "false", "boinktool": "false", "devmode": "false", "gpu": "false", "media": "false", "axprobe": "false", "apps": '["counter"]', "checks": "[]", "specs": '["a b"]',
               "bundles": "[]", "lives": '["x"]', "releases": '["counter"]', "shots": "[]", "games": "[]", "oses": '["macos-15"]'})


def self_test():
    here = os.path.abspath(__file__)
    fails = 0
    work = tempfile.mkdtemp(prefix="macos-summary.", dir=os.environ.get("TMPDIR"))

    def run(jobs, out, pages=1):
        jf, sf = os.path.join(work, "jobs.json"), os.path.join(work, "select.json")
        # `gh api --paginate` prints one object a page.
        step = max(1, len(jobs) // pages)
        with open(jf, "w") as f:
            for k in range(0, len(jobs), step):
                f.write(json.dumps({"total_count": len(jobs), "jobs": jobs[k:k + step]}) + "\n")
        with open(sf, "w") as f:
            json.dump(out, f)
        p = subprocess.run([sys.executable, "-I", here, jf, sf], capture_output=True, text=True, timeout=60)
        return p.returncode, p.stdout

    def case(name, jobs, out, want, needle=None, pages=1):
        nonlocal fails
        code, text = run(jobs, out, pages)
        ok = code == want and (needle is None or needle in text)
        print("macos-summary: self-test: %-52s exit %d (want %d) %s" % (name, code, want, "ok" if ok else "FAIL"))
        if not ok:
            fails += 1
            print(text)

    case("all passed (3 probes not selected, skipped)", _all(), SELECT, 0, "0 failed.", pages=3)
    case("a selected job skipped (engine)", _all(engine=_job("engine", "skipped", 0)), SELECT, 1, "SKIPPED but selected")
    case("an unselected job skipped (probe, axprobe, stubprobe)", _all(), SELECT, 0, "| probe | skipped |")
    case("stubprobe selected and skipped", _all(), dict(SELECT, stubprobe="true"), 1, "| stubprobe | SKIPPED but selected")
    case("boinktool selected and skipped", _all(), dict(SELECT, boinktool="true"), 1, "| boinktool | SKIPPED but selected")
    case("boinktool selected and passed", _all(boinktool=_job("boinktool", "success")), dict(SELECT, boinktool="true"), 0, "| boinktool | passed")
    case("gpu selected and failed", _all(gpu=_job("gpu", "failure", 2)), dict(SELECT, gpu="true"), 1, "| gpu | failed")
    case("media selected and failed", _all(media=_job("media", "failure", 2)), dict(SELECT, media="true"), 1, "| media | failed")
    case("a game selected and its job skipped", _all(), dict(SELECT, games='["dots"]'), 1, "| games | SKIPPED but selected")
    case("a selected job that is not in the run", [j for j in _all() if j["name"] != "host"], SELECT, 1, "| host | MISSING")
    case("no runner: cancelled, 0 steps", _all(host=_job("host", "cancelled", 0)), SELECT, 1, "no runner")
    case("cancelled with steps (a timeout)", _all(host=_job("host", "cancelled", 3)), SELECT, 1, "cancelled or timed out")
    case("0 steps, conclusion null", _all(host=_job("host", None, 0)), SELECT, 1, "never ended")
    case("conclusion null with steps", _all(host=_job("host", None, 2)), SELECT, 1, "never ended")
    case("a failed job", _all(host=_job("host", "failure", 2)), SELECT, 1, "| host | failed")
    case("a matrix job skipped, selected (apps (macos-15))", _all(**{"apps (macos-15)": _job("apps (macos-15)", "skipped", 0)}), SELECT, 1, "SKIPPED but selected")
    case("apps unselected by both outputs, skipped", _all(**{"apps (macos-15)": _job("apps (macos-15)", "skipped", 0)}), dict(SELECT, apps="[]", checks="[]"), 0)
    case("apps selected by checks alone, skipped", _all(**{"apps (macos-15)": _job("apps (macos-15)", "skipped", 0)}), dict(SELECT, apps="[]", checks='["x"]'), 1)
    # release-bundle selected, host not selected (host skipped): the run has release-bundle, and it passes or is red.
    nohost = dict(SELECT, host="false")
    case("release-bundle selected, host not selected: both ran/skipped", _all(host=_job("host", "skipped", 0)), nohost, 0, "| host | skipped |")
    case("release-bundle selected, host not selected: it was skipped", _all(host=_job("host", "skipped", 0), **{"release-bundle": _job("release-bundle", "skipped", 0)}), nohost, 1, "| release-bundle | SKIPPED but selected")
    case("release-bundle selected, its Linux boink archive skipped", _all(**{"boink-macos-archive": _job("boink-macos-archive", "skipped", 0)}), SELECT, 1, "| boink-macos-archive | SKIPPED but selected")
    case("the summary's own row is left out", _all(summary=_job("summary", "failure", 1)), SELECT, 0, None)

    # The workflow: summary needs every job, and the rules of this file are the `if` of each job.
    try:
        import yaml
    except ImportError:
        sys.exit("macos-summary: the Python package PyYAML is missing (sudo apt install python3-yaml)")
    wf = os.path.join(os.path.dirname(here), "..", ".github", "workflows", "macos.yml")
    jobs = yaml.safe_load(open(wf, encoding="utf-8"))["jobs"]
    others = set(jobs) - {SELF}
    needs = jobs[SELF]["needs"]
    needs = {needs} if isinstance(needs, str) else set(needs)
    if needs != others:
        fails += 1
        print("macos-summary: self-test: summary needs %s; the jobs are %s: FAIL (missing %s, extra %s)" % (sorted(needs), sorted(others), sorted(others - needs), sorted(needs - others)))
    else:
        print("macos-summary: self-test: summary needs all %d other jobs ok" % len(others))
    for name in sorted(others - ALWAYS):
        got = sorted(set(re.findall(r"needs\.select\.outputs\.(\w+)", str(jobs[name].get("if", "")))))
        got = [k for k in got if k != "oses"]
        if name not in RULES or sorted(RULES[name]) != got:
            fails += 1
            print("macos-summary: self-test: job %s: the `if` names the outputs %s, the rule here %s: FAIL" % (name, got, RULES.get(name)))
    if set(RULES) != others - ALWAYS:
        fails += 1
        print("macos-summary: self-test: the rules are for %s; the jobs are %s: FAIL" % (sorted(RULES), sorted(others - ALWAYS)))
    else:
        print("macos-summary: self-test: the %d selection rules equal the `if` of the jobs ok" % len(RULES))
    # release-bundle waits for host and still runs when host is skipped (not selected), not when host failed.
    rb = jobs.get("release-bundle", {})
    need = rb.get("needs")
    need = {need} if isinstance(need, str) else set(need or ())
    cond = str(rb.get("if", ""))
    for ok, what in (("host" in need and "select" in need, "needs select and host"),
                     ("boink-macos-archive" in need, "needs boink-macos-archive (the archived boink it tests)"),
                     ("needs.boink-macos-archive.result == 'success'" in cond, "its `if` needs the archive job to have passed"),
                     ("!cancelled()" in cond, "its `if` has !cancelled()"),
                     ("needs.host.result == 'success'" in cond and "needs.host.result == 'skipped'" in cond, "its `if` accepts a host that succeeded or was skipped"),
                     ("needs.select.outputs.release_bundle == 'true'" in cond, "its `if` asks for the selection")):
        if ok:
            print("macos-summary: self-test: release-bundle: %s ok" % what)
        else:
            fails += 1
            print("macos-summary: self-test: release-bundle: %s: FAIL" % what)
    # The step of the workflow calls this script and keeps its exit status.
    step = "\n".join(str(s.get("run", "")) for s in jobs[SELF]["steps"])
    if "scripts/macos-summary.py" not in step or "SELECT" not in step:
        fails += 1
        print("macos-summary: self-test: the step of summary does not run this script on the selection: FAIL")
    for s in jobs[SELF]["steps"]:
        if "scripts/macos-summary.py" in str(s.get("run", "")) and s.get("shell") != "bash":
            fails += 1
            print("macos-summary: self-test: the step has no `shell: bash` (pipefail), so a failed table would not fail it: FAIL")
    for f in os.listdir(work):
        os.remove(os.path.join(work, f))
    os.rmdir(work)
    print("macos-summary: self-test: %s" % ("FAIL (%d)" % fails if fails else "ok"))
    return 1 if fails else 0


def main(argv):
    if argv == ["--self-test"]:
        return self_test()
    args = [a for a in argv if a != "--annotations"]
    if len(args) != 2:
        sys.exit(__doc__)
    jobs = read_jobs(open(args[0]).read())
    out = json.load(open(args[1]))
    text, failed = table(jobs, out, "--annotations" in argv)
    sys.stdout.write(text)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
