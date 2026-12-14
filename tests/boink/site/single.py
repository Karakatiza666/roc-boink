"""The checks and the golden text of a Web.single file (tests/boink/site/run.sh).

    python3 -I single.py check FILE WASM   exit 1 and a line on stderr for each failed check
    python3 -I single.py dump FILE         the golden text of the file
"""
import base64
import hashlib
import re
import sys

OPEN = '<script type="module">'
DATA = '<script type="application/octet-stream" id="boink-wasm">'


def parts(text):
    d = text.index(DATA)
    m = text.index(OPEN)
    end = text.index('</script>', m)
    return text[:d], text[d + len(DATA):text.index('</script>', d)], text[m + len(OPEN):end], text[end:]


def check(path, wasm):
    text = open(path, encoding='utf-8').read()
    head, data, module, tail = parts(text)
    bad = []
    if base64.b64decode(data) != open(wasm, 'rb').read():
        bad.append('the data block is not the wasm')
    csp = re.search(r"script-src 'sha256-([A-Za-z0-9+/=]+)' 'wasm-unsafe-eval'; object-src 'none'; base-uri 'none'", head)
    if not csp:
        bad.append('no CSP meta with a hash')
    elif csp.group(1) != base64.b64encode(hashlib.sha256(module.encode('utf-8')).digest()).decode():
        bad.append('the CSP hash is not the SHA-256 of the module script')
    if re.search(r'^\s*(export|import)\b', module, re.M):
        bad.append('the module has an export or an import')
    if module.count('</script') or text.count('<script') != 2:
        bad.append('more than two script tags')
    if re.search(r'<(link|script)[^>]*\s(src|href)="[^"]*(runtime|boot|\.wasm|router)', head):
        bad.append('the file loads another file')
    for line in bad:
        print('single: ' + line, file=sys.stderr)
    return 1 if bad else 0


def dump(path):
    text = open(path, encoding='utf-8').read()
    head, data, module, tail = parts(text)
    out = ['== head', re.sub(r"sha256-[A-Za-z0-9+/=]+", 'sha256-HASH', head).rstrip('\n'), '== wasm', data, '== addons']
    out += [l for l in module.split('\n') if re.match(r'^  \w+: lazy\(\(\) => \{$', l) or re.match(r'^    return \{ [\w, ]+ \};$', l)]
    out += ['== boot', module[module.index('const b64'):].rstrip('\n'), '== tail', tail.rstrip('\n')]
    print('\n'.join(out))
    return 0


if sys.argv[1] == 'check':
    sys.exit(check(sys.argv[2], sys.argv[3]))
sys.exit(dump(sys.argv[2]))
