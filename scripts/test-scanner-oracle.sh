#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ulimit -c 0
python3 - "$@" <<'PY'
import csv
import difflib
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess as sp
import sys
import tempfile

regen = ['bash', 'scripts/regen-proto.sh']
scanner = ['wayland-scanner', '--strict']
fixtures = Path('tests/proto_scanner')


def require(ok, why):
    if not ok:
        raise SystemExit(why)


def scan(xml, mode, dest):
    result = sp.run([*scanner, mode, xml, dest], capture_output=True, text=True)
    require(not result.returncode and not result.stderr, f'{xml}: {mode}: {result.stderr}')
    return dest.read_text()


# Only discover symbol names in generated source. The compiled definitions
# supply every opcode, name, signature, version and enum value.
def upstream(work, specs):
    headers, calls, sources = [], [], []
    for i, (xml, _, _) in enumerate(specs):
        source = work / f'p{i}.c'
        sources.append(source)
        code = scan(xml, 'private-code', source)
        names = re.findall(r'const struct wl_interface (\w+_interface) =', code)
        require(names, f'{xml}: missing interface definitions')
        for name in names:
            headers.append(f'extern const struct wl_interface {name};')
            calls.append(f'dump(&{name});')
        header = work / f'p{i}.h'
        enums = scan(xml, 'enum-header', header)
        headers.append(f'#include "{header.name}"')
        for key in re.findall(r'^\s*([A-Z0-9_]+)\s*=', enums, re.M):
            calls.append(f'printf("enum {key} %u\\n", (unsigned){key});')

    # cursor-shape references an interface outside the tracked protocols.
    tablet = Path(os.environ['BWL_WAYLAND_PROTOCOLS_DIR']) / 'stable/tablet/tablet-v2.xml'
    scan(tablet, 'private-code', work / 'tablet.c')
    main = work / 'dump.c'
    main.write_text(r'''
#include <stdio.h>
#include <wayland-util.h>
static void dump(const struct wl_interface *iface) {
    printf("version %s %d\n", iface->name, iface->version);
    for (int d = 0; d < 2; d++) {
        const struct wl_message *messages = d ? iface->events : iface->methods;
        int count = d ? iface->event_count : iface->method_count;
        for (int i = 0; i < count; i++)
            printf("%s %s %d %s %s\n", d ? "event" : "request", iface->name,
                   i, messages[i].name, messages[i].signature);
    }
}
''' + '\n'.join(headers + ['int main(void) {'] + calls + ['return 0;', '}']))
    flags = sp.check_output(['pkg-config', '--cflags', 'wayland-client'], text=True).split()
    binary = work / 'dump'
    sp.run(['clang', *flags, *sources, work / 'tablet.c', main, '-o', binary], check=True)
    return sorted(sp.check_output([binary], text=True).splitlines())


letters = dict(i32='i', u32='u', fixed='f', str='s', str_opt='?s', object='o',
               object_opt='?o', new_id='n', untyped_new_id='sun', array='a', fd='h')


# Non-null objects and typed new_ids both use put_u32. Normalize per operation,
# before concatenation: a single untyped_new_id and three separate reads can
# otherwise both spell "sun".
writer_letters = dict(letters, object='u', new_id='u')


def signature(body, prefix, table=letters):
    return ''.join(table[k] for k in re.findall(prefix + r'(\w+)\(', body))


def emitted(path):
    text = path.read_text()
    values = {k: int(v, 0) for k, v in re.findall(r'pub const (\w+): u32 = (\w+)u32', text)}
    for key, name in re.findall(r'pub const (\w+)_INTERFACE: str = "(\w+)"', text):
        require(key == name.upper(), f'{path}: interface mismatch {key}')
        yield f'version {name} {values.pop(key + "_VERSION")}'
    for key, value in values.items():
        yield f'enum {key} {value}'

    opcodes = dict(re.findall(r'pub const (\w+): u16 = (\d+)u16', text))
    versions = {}
    for iface, direction, body in re.findall(r'/// Decoded `(\w+)` (request|event)\.\n(.*?)\n}', text, re.S):
        tag = 'REQ' if direction == 'request' else 'EVT'
        for msg, since in re.findall(r'/// `(\w+)`(?:, since version (\d+))?(?:, destructor)?\.', body):
            key = f'{iface}_{tag}_{msg}'.upper()
            versions[key] = (iface, direction, msg, since or '1')
    requests = {}
    for iface, body in re.findall(r'pub fn (\w+)_request_since\(.*?\n(.*?)\n}', text, re.S):
        for key, since in re.findall(r'(\w+) => \.Some\((\d+)u32\)', body):
            requests[key] = (iface, since)
    encoders = {}
    for name, key, body in re.findall(r'pub fn encode_(\w+)\([^\n]*\n    w.begin_msg\(obj_id, (\w+)\)(.*?)\n}', text, re.S):
        encoders[key] = (name, signature(body, r'w\.put_'))
    for iface, direction, body in re.findall(r'pub fn decode_(\w+)_(request|event)\([^\n]*\n(.*?)\n}', text, re.S):
        for key, arm in re.findall(r'(\w+) => \{(.*?)\n        }', body, re.S):
            owner, kind, msg, since = versions.pop(key)
            if direction == 'request' and requests.pop(key) != (iface, since):
                yield f'{key}: request_since mismatch'
            if (owner, kind) != (iface, direction):
                yield f'{key}: decoder mismatch'
            sig = signature(arm, r'r\.read_')
            encoded = signature(arm, r'r\.read_', writer_letters)
            if encoders.pop(key) != (f'{iface}_{msg}', encoded):
                yield f'{key}: encoder mismatch'
            prefix = '' if since == '1' else since
            yield f'{direction} {iface} {opcodes.pop(key)} {msg} {prefix}{sig}'
    require(not (opcodes or versions or encoders or requests), f'{path}: unmatched messages')


def compare(expected, tree, specs):
    actual = sorted(line for _, file, _ in specs for line in emitted(tree / file))
    return list(difflib.unified_diff(expected, actual, 'wayland-scanner', 'bwl', lineterm=''))


def self_test(work, specs, expected):
    tree = shutil.copytree('proto', work / 'mutant')
    path = tree / 'wayland.blood'
    original = path.read_text()
    for label, old, new in [
        ('opcode', 'WL_DISPLAY_REQ_SYNC: u16 = 0', 'WL_DISPLAY_REQ_SYNC: u16 = 9'),
        ('since', 'WL_DISPLAY_REQ_SYNC => .Some(1u32)', 'WL_DISPLAY_REQ_SYNC => .Some(2u32)'),
        ('nullability', 'r.read_object_opt(', 'r.read_object('),
        ('enum', 'WL_DISPLAY_ERROR_INVALID_OBJECT: u32 = 0', 'WL_DISPLAY_ERROR_INVALID_OBJECT: u32 = 9'),
    ]:
        require(old in original, f'missing mutation site: {old}')
        path.write_text(original.replace(old, new, 1))
        diff = compare(expected, tree, specs)
        require(diff, f'undetected {label} mutation')
        print(f'self-test: caught {label}:', next(line for line in diff if line.startswith('+') and not line.startswith('+++')))


def corpus(work):
    gen = work / 'bwl-gen'
    sp.run([*regen, '--build-generator', gen], check=True)
    dest = work / 'out'
    dest.mkdir()
    out = dest / 'output.blood'
    with (fixtures / 'manifest.tsv').open() as f:
        rows = list(csv.DictReader(f, delimiter='\t'))
    require(len(rows) == 79, 'incomplete corpus')
    for row in rows:
        xml = fixtures / row['file']
        up = sp.run([*scanner, 'private-code', xml, os.devnull], capture_output=True)
        status = 'reject' if up.returncode else 'accept'
        require(status == row['upstream'], f'{xml}: upstream {status}: {up.stderr}')
        out.write_bytes(b'sentinel')
        result = sp.run([gen, xml, out, 'bwl.proto.fixture'], capture_output=True, text=True)
        if row['rule'] == 'ok':
            ok = result.returncode == 0 and not result.stderr and out.read_text().startswith('/// Wayland')
        else:
            pattern = rf"{re.escape(str(xml))}:{row['line']}:[1-9]\d*: error\[{row['rule']}\]: .+\n"
            ok = (result.returncode == 1 and re.fullmatch(pattern, result.stderr)
                  and out.read_bytes() == b'sentinel')
        require(ok and list(dest.iterdir()) == [out], f'{xml}: {result}')
    print('scanner: 79 CLI and upstream fixture expectations matched')


def tree_hash(tree):
    return [(p.relative_to(tree), hashlib.sha256(p.read_bytes()).digest())
            for p in sorted(tree.rglob('*')) if p.is_file()]


def atomic_regen(work, specs):
    repo = shutil.copytree('.', work / 'repo', ignore=shutil.ignore_patterns('.git', '.blood'))
    tree = repo / 'proto'
    # A stale first module makes partial writes observable before the bad core XML.
    with (tree / specs[0][1]).open('a') as f:
        f.write('// stale\n')
    before = tree_hash(tree)
    bad = (fixtures / '45_req_evt_same_name.xml').resolve()
    failed = sp.run(regen, cwd=repo, env=dict(os.environ, BWL_WAYLAND_XML=str(bad)),
                    capture_output=True, text=True)
    require(failed.returncode == 1 and f'{bad}:5:' in failed.stderr and 'error[symbol]' in failed.stderr,
            f'expected generator failure: {failed}')
    require(before == tree_hash(tree), 'partial regeneration after invalid input')
    sp.run(regen, cwd=repo, check=True)
    require(tree_hash(Path('proto')) == tree_hash(tree), 'successful regeneration changed tree')
    print('scanner: failed regeneration preserved tree; successful exchange restored it')


require(sys.argv[1:] in ([], ['--self-test']), 'usage: test-scanner-oracle.sh [--self-test]')
with tempfile.TemporaryDirectory(prefix='bwl-oracle.') as tmp:
    work = Path(tmp)
    specs = [s.split('|') for s in sp.check_output([*regen, '--list-specs'], text=True).splitlines()]
    require(len(specs) == 43, 'incomplete protocol list')
    expected = upstream(work, specs)
    enums = sum(line.startswith('enum ') for line in expected)
    require(enums == 580 and len(expected) - enums == 783, 'incomplete upstream manifest')
    diff = compare(expected, Path('proto'), specs)
    require(not diff, '\n'.join(diff))
    print('scanner: 43 modules, 783 interface/message rows and 580 enum values matched')
    if sys.argv[1:]:
        self_test(work, specs, expected)
    else:
        corpus(work)
        atomic_regen(work, specs)
PY
