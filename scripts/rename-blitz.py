#!/usr/bin/env python3
"""The rename of the platform "desktop" (Blitz) to "blitz", one time, on a clean tree.

  scripts/rename-blitz.py            check the tree, print what would change, change nothing
  scripts/rename-blitz.py --apply    git mv of the tracked paths, then the contents
  scripts/rename-blitz.py --report   the remaining-"desktop" report of the tree as it is

--apply refuses a dirty tree, a tracked path with "desktop" that no rule names, a path or
identifier collision, and a tree that lacks an anchor (ANCHORS). On a tree that is renamed
already it changes nothing and prints the report. It makes no commit.

The rules are in groups: PATHS (names of files and directories), TOKENS (paths, commands,
step ids, crate and archive names: every file in scope), HOST (the host word of the specs),
WORDS (files where a bare `desktop` is the host or platform word) and PHRASES (comments and
messages, "the desktop host" to "the Blitz host"). Docs get TOKENS and HOST only: their prose
is by hand. Line:column positions of one-line spec texts in packages/spec move with the text
(shift_positions); the specs' goldens must be run again (they are mapped here, not trusted).
"""
import collections
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, ".tmp", "rename-blitz")
HAS = re.compile(r"desktop", re.I)

# ---------------------------------------------------------------- scope

# Not changed, with the reason the report gives.
SKIP = [
    (r"CHANGELOG\.md$", "history (CHANGELOG)"),
    (r"docs/BOINK_RENAME\.md$|scripts/rename-(boink|blitz)\.py$", "the rename tools and the Boink rename plan"),
    (r"scripts/api-check\.sh$", "history (older tags had the DVUI platform at platforms/desktop)"),
    (r"platforms/(desktop|blitz)/patches/.*(\.patch|/series|/source)$", "upstream patch files"),
    (r"(platforms|packages|examples|docs|tests/unit)/dvui/", "DVUI (frozen; its own desktop names)"),
    (r"scripts/package-dvui\.sh$", "DVUI (frozen; its own desktop names)"),
    (r"(reference|experiments)/", "reference and experiments (records)"),
]
# The DVUI design documents: there `platforms/desktop` is what is platforms/dvui now. Only
# paths that the Blitz platform alone has (DVUI_DOC_TOKENS) are renamed in them.
DVUI_DOCS = re.compile(r"docs/gpu/(?!(blitz-design|PERF-PASS)\.md$)")
DVUI_DOC_TOKENS = re.compile(r"platforms/desktop(?=/host/src/|/patches/|/sched/)")

PATHS = [
    (r"^(platforms|examples|tests)/desktop/", r"\1/blitz/"),
    (r"^tests/boink/flavor/desktop/", "tests/boink/flavor/blitz/"),
    (r"^examples/(\w+)/desktop\.roc$", r"examples/\1/blitz.roc"),
    (r"^scripts/desktop\.sh$", "scripts/blitz.sh"),
    (r"^scripts/desktop-crt\.py$", "scripts/blitz-crt.py"),
    (r"^scripts/(dev|package)-desktop\.sh$", r"scripts/\1-blitz.sh"),
    (r"\.desktop\.verdict$", ".blitz.verdict"),
    (r"^tests/parity/(\w+)/(\w+)_desktop\.roc$", r"tests/parity/\1/\2_blitz.roc"),
]
# Tracked paths that keep "desktop".
PATHS_KEEP = re.compile(r"platforms/(blitz|dvui)/Desktop\.roc$|platforms/blitz/host/src/hostio/desktop\.rs$|platforms/blitz/patches/")
ANCHORS = [
    "platforms/desktop/main.roc", "platforms/desktop/Desktop.roc", "platforms/desktop/host/Cargo.toml",
    "platforms/desktop/host/src/hostio/desktop.rs", "platforms/desktop/patches/blitz/series",
    "platforms/desktop/.gitignore", "examples/desktop/todos.roc", "tests/desktop/macos/ax-check.sh",
    "tests/boink/flavor/desktop/main.roc", "scripts/desktop.sh", "scripts/dev-desktop.sh",
    "scripts/package-desktop.sh", "scripts/desktop-crt.py", "zig/boink/src/flavor.zig",
    "packages/spec/Step.roc", "perf/sizes.tsv",
]
# Text that must be in the tree before the rename (a changed spelling needs a new rule).
ANCHOR_TEXT = [
    ("zig/boink/src/dev.zig", "const Host = enum { web, desktop };"),
    ("zig/boink/src/flavor.zig", "pub const Platform = enum { web, desktop };"),
    ("packages/spec/Step.roc", 'Step.not_yet(s, "desktop")'),
    ("packages/spec/Step.roc", '(host == Desktop) "desktop" else "DVUI"'),
    ("platforms/desktop/host/Cargo.toml", 'name = "boink-desktop-host"'),
    ("platforms/desktop/host/Cargo.toml", ".tmp/desktop/blitz-src"),
    (".gitignore", "platforms/desktop/targets/"),
]

B = r"(?<![A-Za-z0-9_-])"
E = r"(?![A-Za-z0-9_-])"

TOKENS = [
    # The archive, the crate, the Windows test bundle.
    (r"boink-desktop-sdk-", "roc-boink-blitz-"),
    (r"boink-desktop-sdk\b", "roc-boink-blitz"),
    (r"boink([-_])desktop([-_])host", r"roc\1boink\1blitz\2host"),
    (r"boink-desktop-", "roc-boink-blitz-"),
    (r"dist/desktop-", "dist/blitz-"),
    # Directories. `\` is the separator in tests/desktop/windows/*.ps1.
    (r"\b(platforms|examples|tests)([/\\])desktop(?![A-Za-z0-9_.-]|\.roc)", r"\1\2blitz"),
    (r"\b(platforms|examples|tests)/desktop(?=\.(?:[^A-Za-z0-9]|$))", r"\1/blitz"),
    (r"\btests_desktop_", "tests_blitz_"),
    (r"\.\./desktop/(?=todomvc_tpl)", "../blitz/"),
    (r"flavor/desktop/", "flavor/blitz/"),
    (r"\.boink/(<app>|app|todos|\$\w+)/desktop\b", r".boink/\1/blitz"),
    (r"\.tmp/desktop(?![A-Za-z0-9_])", ".tmp/blitz"),
    (r"\ba11y-desktop\b", "a11y-blitz"),
    (r"\.tmp/(dev|spec)-desktop", r".tmp/\1-blitz"),
    # Scripts and step ids.
    (r"\bdesktop\.sh\b", "blitz.sh"),
    (r"\b(dev|package)-desktop\b", r"\1-blitz"),
    (r"\bdesktop-crt\b", "blitz-crt"),
    (r"\bspec-desktop\b", "spec-blitz"),
    (B + r"desktop(?=-(?:host|test|a11y|cross|window|windows|dev-window|release-smoke)(?:\b|-))", "blitz"),
    # App files named for the platform.
    (r"(?<![A-Za-z0-9_])desktop\.roc\b", "blitz.roc"),
    (r"\b(anim)_desktop\b", r"\1_blitz"),
    (r"\.desktop\.verdict\b", ".blitz.verdict"),
    # Command line values, usage and the size record's keys.
    (r"(--(?:host|platform)[= ])desktop\b", r"\1blitz"),
    (r"\bweb(\\?)\|desktop\b", r"web\1|blitz"),
    (r"(?<=\|)desktop(?=\|)", "blitz"),
    (r"(spec-from-txt\.py|spec-driver\.sh|react\.py) desktop\b", r"\1 blitz"),
    (r"(?<![A-Za-z0-9_./-])desktop(?=\\?/libhost)", "blitz"),
    # Identifiers.
    (r"\bdesktop_runs\b", "blitz_runs"),
    (r"\bdesktop_part\b", "blitz_part"),
    (r"(?<=[ \[(/\"_])desktop_(?=tpl\b|dev\b)", "blitz_"),
]

HOSTS = r"(?:native|web|dvui|dvui-walk|macos|desktop|blitz)"
HOST = [
    (r"(\((?:only|hosts)(?: " + HOSTS + r")*?) desktop" + E, r"\1 blitz"),
    (r"^((?:only|hosts)(?: " + HOSTS + r")*?) desktop" + E, r"\1 blitz"),
    (r"does not run on desktop:", "does not run on blitz:"),
    # Messages of Step.roc that print the host word (`Step.host_name`).
    (r"\bthe desktop (?=runner needs an )", "the blitz "),
    (r"\b(does not run on blitz: the) desktop (?=platform|task layer|driver)", r"\1 Blitz "),
    (r"^(# columns: checkpoint kind .*)\bdesktop\b", r"\1blitz"),
    (r"(\(?test \\?\")Desktop (?=\w+/)", r"\1Blitz "),
]

# Files whose bare word `desktop` is the host or platform word.
WORDS = re.compile(
    r"^(scripts/(blitz|dev-blitz|package-blitz|ci|glue|perf-record|react|spec-driver)\.sh|scripts/(spec-from-txt|blitz-crt|react)\.py"
    r"|zig/boink/src/(dev|flavor|main|schema)\.zig|packages/spec/.*\.roc|tests/spec/emit\.roc|perf/sizes\.tsv"
    r"|tests/boink/(dev_keep|flavor)/run\.sh|platforms/spec/run\.sh)$")
# Files of the Blitz platform, where "the desktop host" is this host, never DVUI's.
OWN = re.compile(r"^(platforms|tests|examples)/blitz/|^examples/\w+/blitz\.roc$|^tests/boink/flavor/blitz/|^(tests/(parity|spec)|packages/ui|examples/widgets)/"
                 r"|^platforms/web/www/(runtime\.js|serve\.mjs|test-clock\.js)$|^\.gitignore$|^scripts/spec-parity-mutants\.txt$")
ROC_TAG = re.compile(r"^(packages/spec/.*|tests/spec/emit)\.roc$")
DOC = re.compile(r"\.md$")

# What a bare word rule and a phrase rule never touch, with the reason the report gives.
KEEP = [
    (r"(?:org[./])?freedesktop[\w./]*|org\.gnome\.desktop[\w.]*|(?:xdg|XDG)[- ]desktop(?:[- ]portal)?|portal[./]Desktop|portal/desktop|get_desktop|\bdesktop(?:\s+(?:\*|#|//!?)?\s*)?portal", "freedesktop, XDG and GNOME names"),
    (r"\[Desktop Entry\]|applications/[^ ]*\.desktop|\$name\.desktop|\bdesktop entry", "freedesktop, XDG and GNOME names"),
    (r"hostio(?:::|/)desktop|\bmod desktop\b|\bdesktop::\w+|`desktop`: the clipboard", "hostio::desktop"),
    (r"\bdesktop ?: Bool|\ballow\.desktop|`desktop` the clipboard", "core Io Allow.desktop"),
    (r"pf\.Desktop|\bDesktop\.\w+!?|^\s*import Desktop$|\bDesktop ::|(?<=, )Desktop(?=, (?:File|Process))", "pf.Desktop and Desktop.roc"),
    (r"\bdesktop!|\bdesktop (?:notification|settings)", "the user's desktop (pf.Desktop, fsprobe's desktop!)"),
    (r"\bdesktop (?:session|manager)", "the desktop session (an owner) or the user's session"),
    (r"[Dd]esktop(?:\s+(?:#|;|\*|//[/!]?)?\s*)work\s+(?:(?:#|;|\*|//[/!]?)\s*)?queue|[Dd]esktop queue(?! item)", "the heading \"Desktop work queue\" (blitz-design.md 12)"),
    (r"[Dd]esktop: embedded", "a heading of the DVUI design document"),
    (r"on a desktop whose inotify|(?:Wayland|live|shared) desktop|desktop chromium|[Tt]he desktop around|[Ff]iles, processes,?(?: timers,)?(?: and)?(?: the)? desktop|clock\), the desktop|the desktop \(env", "the user's desktop"),
    (r"\b[Dd]esktop (?:apps?|platforms|executable)\b|desktop OSes", "generic word (a desktop app)"),
]
KEEP_RX = [(re.compile(p, re.M), why) for p, why in KEEP]
KEEP_ANY = re.compile("|".join("(?:%s)" % p for p, _ in KEEP), re.M)

NOUN = (r"(?:dev host|spec (?:drivers?|runners?|host)|task layer|drivers?|runners?|harness(?:es)?|platform(?!s)|hosts?|engine|adapter|flavors?|windows?|"
        r"TodoMVC|todos|copy|half|side|rows?|text|suites?|gates?|specs?|tests?|examples?|output|builds?|map|task|glue|SDK|libhost\.a|"
        r"`ops` flavor|extension|widgets|one)\b")
# White space in running text, with the start of a comment line in it.
GAP = r"(?:[ \t]+|[ \t]*\n[ \t]*(?:##?|//[/!]?|;+|\*)?[ \t]*)"
# Safe in every code file: only the Blitz platform has these.
PHRASES_ALL = [
    (r"\bBlitz desktop (platform|host|adapter|driver|engine)\b", r"Blitz \1"),
    (r"\b[Dd]esktop (spec (?:drivers?|runners?|host)|runners?|drivers?|harness)\b", r"Blitz \1"),
    (r"\b[Dd]esktop adapter\b", "Blitz adapter"),
    (r"\b[Dd]esktop(?=,?" + GAP + "(?:and|or)" + GAP + "DVUI" + GAP + r"(?:spec )?(?:drivers?|runners?|hosts?)\b)", "Blitz"),
    (r"\b[Dd]esktop(?=" + GAP + "and" + GAP + "web" + GAP + r"(?:spec )?(?:runners?|drivers?)\b)", "Blitz"),
    (r"\b(web" + GAP + "and" + GAP + ")desktop(?=" + GAP + r"(?:spec )?(?:runners?|drivers?)\b)", r"\1Blitz"),
]
PHRASES_OWN = [
    (r"\bBoink desktop\b", "Boink Blitz"),
    (r"\b[Dd]esktop(?=" + GAP + NOUN + ")", "Blitz"),
    (r"\b[Dd]esktop(?=,?" + GAP + "(?:and|or)" + GAP + r"(?:the )?DVUI\b)", "Blitz"),
    (r"\bthe desktop('s)?(?![\w-])", r"the Blitz host\1"),
    (r"\bThe desktop('s)?(?![\w-])", r"The Blitz host\1"),
    (r"\b([Aa]|an|no) desktop(?![\w-])", r"\1 Blitz"),
    (r"\b(web" + GAP + "(?:and|or)" + GAP + r")desktop(?![\w-])", r"\1Blitz"),
]
AFTER = [
    (r"\bBlitz (platform|host|adapter) \(Blitz\)", r"Blitz \1"),
    (r"\bBlitz adapter, Blitz\b", "Blitz adapter"),
    (r"\bBlitz [Bb]litz\b", "Blitz"),
]
# Exact texts (file after the rename, old, new), put in before the other rules. Each must be
# in its file before and its new text must be there after (the proof lines of the output);
# else the run stops. They reach skipped files too.
SUPERSEDED = "It is superseded by the Blitz-based `desktop` platform, which is in development."
EXACT = [
    ("packages/spec/Step.roc", 'Step.not_yet(s, "desktop")', 'Step.not_yet(s, "Blitz")'),
    ("packages/spec/Step.roc", '(host == Desktop) "desktop" else "DVUI"', '(host == Blitz) "Blitz" else "DVUI"'),
    ("packages/spec/Step.roc", "and the desktop, DVUI and macOS drivers", "and the Blitz, DVUI and macOS drivers"),
    ("build.zig", '"scripts/spec-driver.sh", "desktop", roc', '"scripts/spec-driver.sh", "blitz", roc'),
    ("build.zig", "the desktop platform's milestone M5", "the Blitz platform's milestone M5"),
    ("scripts/ci.sh", "#   desktop-dev-window scripts", "#   blitz-dev-window   scripts"),
    ("scripts/ci.sh", "(desktop Zig and", "(Blitz Zig and"),
    ("scripts/blitz.sh", "window [APP.roc] the", "window [APP.roc]   the"),
    ("scripts/spec-driver.sh", "# desktop app beside its DVUI one", "# Blitz app beside its DVUI one"),
    ("scripts/hosted-check.py", "(desktop libhost.a,", "(Blitz libhost.a,"),
    ("zig/boink/src/schema.zig", "the web and the Blitz desktop.", "the web and the Blitz host."),
    ("zig/boink/src/main.zig", "the desktop dev host's files", "the Blitz dev host's files"),
    ("zig/boink/src/dev.zig", "/web or desktop: the build output", "/web or blitz: the build output"),
    ("packages/ui/ui.css", "Blitz (the desktop)", "the Blitz host"),
    ("packages/html/Anim.roc", "on the web and the desktop host.", "on the web and the Blitz host."),
    ("packages/html/Html.roc", "## the desktop host after its queue item Q8g", "## the Blitz host after its queue item Q8g"),
    ("platforms/macos/main.roc", "(the desktop platform's ops", "(the Blitz platform's ops"),
    ("platforms/macos/main.roc", "as on the desktop platform.", "as on the Blitz platform."),
    ("platforms/macos/main.roc", "(as the desktop platform's)", "(as the Blitz platform's)"),
    ("hostlib/engine/engine_window_test.zig", "the web host and the desktop engine all run", "the web host and the Blitz adapter all run"),
    ("hostlib/engine/compile.zig", "only 0 and ALL themselves (desktop's", "only 0 and ALL themselves (Blitz's"),
    ("tests/parity/specs/anim_starting.scm", "    ; desktop follows the spec's order", "    ; Blitz host follows the spec's order"),
    ("examples/file_inspector/specs/inspect-html.scm", "on the web and the desktop. On the web", "on the web and the Blitz host. On the web"),
    ("examples/file_inspector/specs/inspect-html.scm", "(the desktop's real task layer", "(the Blitz host's real task layer"),
    ("examples/file_inspector/specs/inspect.scm", "on the web and the desktop:", "on the web and the Blitz host:"),
    ("examples/stopwatch/specs/reload.scm", "on native, desktop and DVUI)", "on native, Blitz and DVUI)"),
    ("tests/blitz/queue/flip_window.roc", "(desktop only: the web", "(Blitz only: the web"),
    ("docs/BOINK_BENCHMARKS.md", r"<sizes\|web\|jfb\|desktop\|dvui>", r"<sizes\|web\|jfb\|blitz\|dvui>"),
    ("docs/BOINK_BENCHMARKS.md", "(web, jfb, desktop, DVUI)", "(web, jfb, blitz, DVUI)"),
    ("docs/BOINK_BENCHMARKS.md", "`web`, `jfb`, `desktop`, `dvui`", "`web`, `jfb`, `blitz`, `dvui`"),
    ("docs/BOINK_BENCHMARKS.md", "`perf-record.sh desktop|dvui`", "`perf-record.sh blitz|dvui`"),
    ("docs/BOINK_BENCHMARKS.md", "`perf-record.sh desktop` and `dvui`", "`perf-record.sh blitz` and `dvui`"),
    ("docs/BOINK_CONSOLIDATE.md", '"desktop" is the desktop host build', '"blitz" is the Blitz host build'),
    ("docs/RECIPES.md", "scripts/desktop.sh host                            # the", "scripts/blitz.sh host                               # the"),
    ("docs/RECIPES.md", "scripts/desktop.sh build examples/desktop/counter.roc   # build", "scripts/blitz.sh build examples/blitz/counter.roc   # build"),
    ("docs/RECIPES.md", "scripts/desktop.sh run examples/desktop/todos.roc       # build", "scripts/blitz.sh run examples/blitz/todos.roc       # build"),
    ("README.md", SUPERSEDED, "It is superseded by the Blitz platform (`platforms/blitz`)."),
    ("docs/dvui/README.md", SUPERSEDED, "It is superseded by the Blitz platform (`platforms/blitz`)."),
    ("packages/dvui/README.md", SUPERSEDED, "It is superseded by the Blitz platform (`platforms/blitz`)."),
    ("platforms/dvui/README.md", SUPERSEDED, "It is superseded by the Blitz platform (`platforms/blitz`)."),
    ("docs/gpu/DVUI-FROZEN.md", "The Blitz-based `desktop` platform, in development, supersedes it.", "It is superseded by the Blitz platform (`platforms/blitz`)."),
]
# The subcommand and the build step that make the patched sources: `blitz` to `sources` (file
# pattern, regex, new). Not in upstream patch files.
SOURCES = [
    (r"", r"\b(blitz\.sh) blitz\b", r"\1 sources"),
    (r"docs/gpu/blitz-design\.md$", r"\(run by `blitz`\)", "(run by `sources`)"),
    (r"scripts/blitz\.sh$", r"^blitz\(\) \{", "sources() {"),
    (r"scripts/blitz\.sh$", r"^\tblitz$", "\tsources"),
    (r"scripts/blitz\.sh$", r"^blitz\) blitz ;;", "sources) sources ;;"),
    (r"scripts/blitz\.sh$", r"(blitz\.sh host +)blitz, then", r"\1sources, then"),
    (r"scripts/package-blitz\.sh$", r'^BUILD_STEPS="blitz ', 'BUILD_STEPS="sources '),
    (r"scripts/package-blitz\.sh$", r"^\tblitz\) cap", "\tsources) cap"),
    (r"scripts/package-blitz\.sh$", r"in this order: blitz \(the", "in this order: sources (the"),
]
# The gate word of BOINK_CONSOLIDATE 6.2 in a Gate cell: `...; web; desktop; DVUI`.
GATE_WORD = re.compile(r"(?<=; )desktop(?=;|\.| \||\*| \*\*| \(engine text)")


def die(msg):
    sys.exit("rename-blitz: " + msg)


def git(*a):
    r = subprocess.run(["git", *a], cwd=ROOT, capture_output=True)
    if r.returncode:
        die("git %s: %s" % (" ".join(a), r.stderr.decode()))
    return r.stdout.decode()


def tracked():
    return [p for p in git("ls-files", "-z").split("\0") if p]


def compiled(rules):
    return [(re.compile(p, re.M), n) for p, n in rules]


TOKENS, HOST, PATHS = compiled(TOKENS), compiled(HOST), compiled(PATHS)
PHRASES_ALL, PHRASES_OWN, AFTER = compiled(PHRASES_ALL), compiled(PHRASES_OWN), compiled(AFTER)
BARE = compiled([(r"(?<![A-Za-z0-9])desktop(?![A-Za-z0-9])", "blitz"), (r"(?<![\w.])Desktop(?![\w.])", "Blitz")])


def new_path(p):
    for rx, n in PATHS:
        p = rx.sub(n, p)
    return p


def skipped(p):
    return next((why for rx, why in SKIP if re.match(rx, p)), None)


def apply(text, rules):
    for rx, n in rules:
        text = rx.sub(n, text)
    return text


def guarded(text, rules):
    """`rules` on `text` with the KEEP texts masked."""
    held = []

    def hold(m):
        held.append(m.group())
        return "\x00%d\x00" % (len(held) - 1)

    text = KEEP_ANY.sub(hold, text)
    text = apply(text, rules)
    return re.sub("\x00(\\d+)\x00", lambda m: held[int(m.group(1))], text)


def convert(p, text):
    """The new content of the file with the new path `p`."""
    for f, old, new in EXACT:
        if f == p:
            text = text.replace(old, new)
    if skipped(p):
        return text
    if DVUI_DOCS.match(p):
        return DVUI_DOC_TOKENS.sub("platforms/blitz", text)
    text = apply(text, TOKENS)
    text = apply(text, HOST)
    for f, old, new in SOURCES:
        if re.match(f, p):
            text = re.sub(old, new, text, flags=re.M)
    if p == "docs/BOINK_CONSOLIDATE.md":
        text = GATE_WORD.sub("blitz", text)
    if DOC.search(p):
        return text
    if ROC_TAG.match(p):
        text = re.sub(r"\bDesktop\b", "Blitz", text)
    rules = list(PHRASES_ALL)
    if OWN.match(p) or WORDS.match(p):
        rules += PHRASES_OWN
    text = guarded(text, rules)
    if p == "scripts/spec-from-txt.py":
        text = re.sub(r"\bdesktop_(?=\w)", "blitz_", text)
        text = re.sub(r"\bDESKTOP_(?=\w)", "BLITZ_", text)
    if WORDS.match(p):
        text = guarded(text, BARE)
    return apply(text, AFTER)


# ---------------------------------------------------------------- positions and columns

POS = re.compile(r"\b(\d+):(\d+)(?=[:\s\"\\,)]|$)")


def shift_of(text, upto):
    """The columns that go before column `upto` (1-based): 2 for each host word there."""
    return 2 * sum(1 for m in re.finditer(r"(?<![\w./-])desktop(?![\w./-])", text) if m.end() < upto)


def shift_positions(p, old, new, log):
    """The `1:C` positions of a spec written as one Roc string, in its expect's paragraph."""
    if not re.match(r"packages/spec/.*\.roc$", p):
        return new
    a, b = old.split("\n\n"), new.split("\n\n")
    if len(a) != len(b):
        die("%s: paragraphs do not match" % p)
    literal = re.compile(r'"((?:\\.|[^"\\])*\(test (?:\\.|[^"\\])*)"')

    def specs_in(text):
        # A multi-line string (`\\\\(test ...`) has no escapes; its first line is line 1.
        return ([s.replace('\\"', '"').split("\\n")[0] for s in literal.findall(text)]
                + re.findall(r"^\s*\\\\(\(test .*)$", text, re.M))

    for i, para in enumerate(a):
        if not any("desktop" in s for s in specs_in(para)):
            continue
        before, after = para.split("\n"), b[i].split("\n")
        names = {m.group(1): specs_in(x) for x in before for m in [re.match(r"\s*(\w+) = ", x)] if m and specs_in(x)}
        for k, x in enumerate(before):
            # The spec of a position: on its line, else the one a name on its line holds.
            near = specs_in(x) or [s for n, v in names.items() if re.search(r"\b%s\b" % n, x) for s in v] or specs_in(para)

            def fix(m):
                line, col = int(m.group(1)), int(m.group(2))
                if line != 1 or col < 3:
                    return m.group()
                ds = {shift_of(s, col) for s in near if len(s) >= col}
                if len(ds) > 1:
                    log.append("%s: position %s is ambiguous (%s): BY HAND: %s" % (p, m.group(), sorted(ds), x.strip()[:90]))
                    return m.group()
                d = ds.pop() if ds else 0
                if d:
                    log.append("%s: position %s -> 1:%d" % (p, m.group(), col - d))
                return "1:%d" % (col - d)

            after[k] = POS.sub(fix, after[k])
        b[i] = "\n".join(after)
    return "\n\n".join(b)


def keep_columns(p, old, new):
    """Comment lines of scripts and Zig: text after a column gap stays at its column."""
    if not p.endswith((".sh", ".zig", ".py")):
        return new
    a, b = old.split("\n"), new.split("\n")
    if len(a) != len(b):
        return new
    gap = re.compile(r"(\s*(?:#|//[!/]?) +(?:\S+ )*\S+)( {2,})(?=\S)")
    for i, (x, y) in enumerate(zip(a, b)):
        if x == y or not re.match(r"\s*(#|//)", x):
            continue
        gx, gy = gap.match(x), gap.match(y)
        if gx and gy and gy.end() < gx.end():
            b[i] = y[: gy.end()] + " " * (gx.end() - gy.end()) + y[gy.end():]
    return "\n".join(b)


def sort_lock(text):
    """Cargo.lock with its packages in cargo's order (by name): the crate's new name moves it."""
    head, *pkgs = text.rstrip("\n").split("\n\n[[package]]\n")
    return "\n\n[[package]]\n".join([head] + sorted(pkgs, key=lambda b: re.match(r'name = "([^"]+)"', b).group(1))) + "\n"


# ---------------------------------------------------------------- run

ID = re.compile(r"[A-Za-z_][A-Za-z0-9_]*(?:-[A-Za-z0-9_]+)*")


def guard(p, old, new):
    """Compound names of the file that become a name it had already."""
    have, now = set(ID.findall(old)), set(ID.findall(new))
    out = []
    for t in sorted(have - now):
        n = t.replace("desktop", "blitz").replace("DESKTOP", "BLITZ")
        if t.lower() != "desktop" and n != t and n in have:
            out.append("%s: %s and %s" % (p, t, n))
    return out


def read(path):
    data = open(path, "rb").read()
    if b"\0" in data:
        return None
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError:
        return None


def klass(p):
    for rx, name in [
        (r"platforms/blitz/host/Cargo\.(toml|lock)$", "G4 host crate name"),
        (r"platforms/blitz/", "G1 platforms/blitz"), (r"tests/blitz/", "G3 tests/blitz"),
        (r"packages/spec/|tests/spec/|platforms/spec/", "G2 spec package, tests/spec, platforms/spec"),
        (r".*\.(scm|verdict|react)$", "G2 specs and goldens of other directories"),
        (r".*\.md$|docs/", "G6 docs"), (r"examples/", "G1 examples"), (r"tests/boink/", "G1 tests/boink"),
        (r"zig/|build\.zig|\.gitignore|hostlib/", "G1 zig, build.zig, .gitignore, hostlib"),
        (r"tests/", "G3 other tests"), (r"scripts/package-blitz\.sh", "G5 archive (package-blitz.sh)"),
        (r"scripts/|perf/|ci/", "G4 scripts, CI, perf"), (r"packages/|platforms/", "G6 comments of other packages and platforms"),
    ]:
        if re.match(rx, p):
            return name
    return "other"


def prove(edits, to):
    """A line for each EXACT, SOURCES and gate-word rule: where its new text is. And the rules
    whose old text is not in the tree, or whose new text did not get there."""
    was = {q: p for p, q, _ in edits}
    now = {q: text for _, q, text in edits}
    proofs, failed = [], []

    def at(q, new):
        n = now[q].count("\n", 0, now[q].index(new)) + 1
        return "%s:%d: %s" % (q, n, now[q].split("\n")[n - 1].strip()[:110])

    for f, old, new in EXACT:
        before = read(os.path.join(ROOT, was[f])) if f in was else ""
        if old not in before or f not in now:
            failed.append("%s: the old text is not there: %r" % (f, old))
        elif new not in now[f] or old in now[f]:
            failed.append("%s: the new text is not there (or the old one is): %r" % (f, new))
        else:
            proofs.append(at(f, new))
    texts = {q: apply(apply(read(os.path.join(ROOT, p)), TOKENS), HOST) for q, p in was.items() if not skipped(q) and not DVUI_DOCS.match(q)}
    for f, old, new in SOURCES:
        hits = {q: len(re.findall(old, t, re.M)) for q, t in texts.items() if re.match(f, q)}
        left = [q for q in hits if re.match(f, q) and re.search(old, now[q], re.M)]
        total = sum(hits.values())
        if not total or left:
            failed.append("sources: %r matches %d, left in %s" % (old, total, left))
        else:
            proofs.append("sources: %r: %d in %s" % (old, total, " ".join(sorted("%s (%d)" % (q, n) for q, n in hits.items() if n))))
    q = "docs/BOINK_CONSOLIDATE.md"
    hits = len(GATE_WORD.findall(read(os.path.join(ROOT, q))))
    if not hits or GATE_WORD.search(now[q]):
        failed.append("the gate word in %s: %d" % (q, hits))
    else:
        proofs.append("gate word: %d cells of %s" % (hits, q))
    for q, text in now.items():
        for m in re.finditer(r"(?i)\bBlitz (?:the )?blitz\b", text):
            if "(" not in m.group() and not re.search(r"blitz\.sh|platforms/|Blitz blitz-", text[m.start() - 12:m.end() + 1]):
                failed.append("%s: %r" % (q, text[m.start() - 30:m.end() + 20]))
    return proofs, failed


def check_tree():
    if git("status", "--porcelain"):
        die("the tree is not clean (git status --porcelain)")
    missing = [a for a in ANCHORS if not os.path.exists(os.path.join(ROOT, a))]
    if missing:
        die("anchors missing: " + " ".join(missing))
    for f, t in ANCHOR_TEXT:
        if t not in read(os.path.join(ROOT, f)):
            die("%s has no %r: the rules need a look" % (f, t))
    taken = [d for d in ("platforms/blitz", "examples/blitz", "tests/blitz", "scripts/blitz.sh") if os.path.exists(os.path.join(ROOT, d))]
    if taken:
        die("exists already: " + " ".join(taken))


def plan_moves():
    files = tracked()
    moves = [(p, new_path(p)) for p in files if new_path(p) != p]
    news = collections.Counter(q for _, q in moves)
    have = set(files)
    bad = [q for q, n in news.items() if n > 1 or q in have]
    if bad:
        die("path collision: " + " ".join(bad))
    odd = [p for p in files if HAS.search(new_path(p)) and not PATHS_KEEP.match(new_path(p)) and not skipped(p)]
    if odd:
        die("tracked paths with \"desktop\" that no rule names: " + " ".join(odd))
    return moves


def report():
    rows, files = collections.Counter(), collections.defaultdict(set)
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "remaining.txt"), "w") as f:
        for p in tracked():
            full = os.path.join(ROOT, p)
            if os.path.islink(full) or not os.path.isfile(full):
                continue
            text = read(full)
            if text is None or not HAS.search(text):
                continue
            base = skipped(p) or ("DVUI design documents (docs/gpu)" if DVUI_DOCS.match(p) else None)
            held = []
            for rx, why in KEEP_RX:
                held += [(m.start(), m.end(), why) for m in rx.finditer(text)]
            for m in HAS.finditer(text):
                n = text.count("\n", 0, m.start()) + 1
                line = text[text.rfind("\n", 0, m.start()) + 1:].split("\n", 1)[0]
                why = base or next((w for a, b, w in held if a <= m.start() < b), None)
                if why is None and DOC.search(p):
                    why = "BY HAND: prose of a document"
                if why is None and re.search(r"dvui", line, re.I):
                    why = "BY HAND: a line that names DVUI too"
                if why is None and re.match(r"\s*(#|//|;|\*|/\*|<!--)", line):
                    why = "BY HAND: a comment"
                if why is None:
                    why = "REVIEW: code, data or a string"
                rows[why] += 1
                files[why].add(p)
                f.write("%s\t%s:%d\t%s\n" % (why, p, n, line.strip()[:220]))
    print("# remaining \"desktop\" (every one: .tmp/rename-blitz/remaining.txt)")
    for why, n in sorted(rows.items()):
        print("%6d in %4d files  %s" % (n, len(files[why]), why))
    for p in sorted(files["REVIEW: code, data or a string"]):
        print("  REVIEW " + p)


def main():
    args = sys.argv[1:]
    if [a for a in args if a not in ("--apply", "--report")]:
        die("usage: [--apply | --report]")
    if "--report" in args:
        return report()
    if not os.path.exists(os.path.join(ROOT, "platforms/desktop/main.roc")) and os.path.exists(os.path.join(ROOT, "platforms/blitz/main.roc")):
        print("# renamed already: nothing to do")
        return report()
    check_tree()
    moves = plan_moves()
    to = dict(moves)
    edits, problems, log, links = [], [], [], []
    for p in tracked():
        full, q = os.path.join(ROOT, p), to.get(p, p)
        if os.path.islink(full):
            t = os.readlink(full)
            if apply(t, TOKENS) != t:
                links.append((q, apply(t, TOKENS)))
            continue
        if (skipped(p) or skipped(q)) and q not in {f for f, _, _ in EXACT} or not os.path.isfile(full):
            continue
        old = read(full)
        if old is None or not HAS.search(old):
            continue
        new = convert(q, old)
        new = shift_positions(q, old, new, log)
        new = keep_columns(q, old, new)
        if q.endswith("Cargo.lock"):
            new = sort_lock(new)
        if new != old:
            problems += guard(q, old, new)
            edits.append((p, q, new))
    proofs, failed = prove(edits, to)
    print("# %d paths to move" % len(moves))
    for d, n in sorted(collections.Counter("/".join(q.split("/")[:2]) for _, q in moves).items()):
        print("%6d  %s" % (n, d))
    print("# %d files with new content, %d links" % (len(edits), len(links)))
    for k, n in sorted(collections.Counter(klass(q) for _, q, _ in edits).items()):
        print("%6d  %s" % (n, k))
    for x in log:
        print("# " + x)
    print("# proofs: %d" % len(proofs))
    print("\n".join("  proof " + x for x in proofs))
    if failed:
        print("\n".join("NO PROOF " + x for x in failed))
        die("rules that no longer match their text: nothing changed")
    if problems:
        print("\n".join("COLLISION " + x for x in problems))
        die("collision guard: not empty, nothing changed")
    print("# collision guard: empty")
    if "--apply" not in args:
        print("# nothing changed (--apply does it)")
        return
    for p, q in moves:
        os.makedirs(os.path.dirname(os.path.join(ROOT, q)), exist_ok=True)
        git("mv", p, q)
    for _, q, new in edits:
        with open(os.path.join(ROOT, q), "w", encoding="utf-8", newline="") as f:
            f.write(new)
    for q, t in links:
        os.remove(os.path.join(ROOT, q))
        os.symlink(t, os.path.join(ROOT, q))
    git("add", "-u")
    for top in ("platforms/desktop", "examples/desktop", "tests/desktop", "tests/boink/flavor/desktop"):
        # git mv leaves empty directories. What is not empty has ignored files (build outputs).
        for d, _, _ in sorted(os.walk(os.path.join(ROOT, top)), reverse=True):
            if not os.listdir(d):
                os.rmdir(d)
        if os.path.isdir(os.path.join(ROOT, top)):
            print("# left: %s (ignored files only: build outputs to delete)" % top)
    report()


if __name__ == "__main__":
    main()
