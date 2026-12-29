#!/usr/bin/env python3
"""Audit all stable Preview3 declarations against a pinned WebAssembly/WASI checkout."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import subprocess
import tempfile

from wasi_preview2_contract import REPO, require, run, worlds


def declarations(tool, package, output):
    """Ignore file order only. Keep annotations, nested members and world order."""
    run(tool, package, [], '--no-docs', '--out-dir', str(output))
    result = {}
    for path in output.rglob('*.wit'):
        source = path.read_text()
        # wasm-tools prints one package line followed by unindented top-level
        # blocks. Closing braces inside an interface are always indented.
        package_line, body = source.split('\n', 1)
        blocks = re.split(r'(?m)^}$', body)
        require(not blocks[-1].strip(), f'unparsed declarations in {path}')
        require(package_line not in result, f'duplicate {package_line}')
        result[package_line] = sorted(block.strip() for block in blocks[:-1])
    return result


def check_guests(tool, package, version, output):
    """Generate all imports from upstream WIT, then supply the guest entrypoints."""
    for name, world in [('cli', 'command'), ('http', 'service')]:
        text = subprocess.check_output([
            tool, 'component', 'embed', package, '-w', f'wasi:{name}/{world}@{version}',
            '--dummy-names', 'legacy', '--async-callback', '-t',
        ], text=True)
        bindings = {}
        pattern = r'\(import "([^"]+)" "([^"]+)" \(func \(;(\d+);\)'
        for namespace, field, index in re.findall(pattern, text):
            bindings[(namespace.split('@')[0], field)] = index

        def call(interface, op):
            return 'call ' + bindings[('wasi:' + interface, op)]

        def finish(interface, method):
            return 'call ' + bindings[('[export]wasi:' + interface, '[task-return]' + method)]

        intrinsics = ''
        if name == 'cli':
            # Read one argument starting with 'a', check the clock and the
            # empty preopen list, then create, inspect and release a TCP socket.
            body = f"""
    i32.const 8
    {call('cli/environment', 'get-arguments')}
    i32.const 12 i32.load i32.const 1 i32.ne if unreachable end
    i32.const 8 i32.load i32.load i32.load8_u i32.const 97 i32.ne if unreachable end
    {call('clocks/monotonic-clock','get-resolution')}
    i64.const 1000 i64.ne if unreachable end
    i32.const 32
    {call('filesystem/preopens','get-directories')}
    i32.const 36 i32.load if unreachable end
    i32.const 0 i32.const 48
    {call('sockets/types','[static]tcp-socket.create')}
    i32.const 48 i32.load8_u if unreachable end
    i32.const 52 i32.load
    {call('sockets/types','[method]tcp-socket.get-address-family')}
    if unreachable end
    i32.const 52 i32.load
    {call('sockets/types','[resource-drop]tcp-socket')}
    {call('random/random','get-random-u64')} drop
    i32.const 0
    {finish('cli/run', 'run')}
    i32.const 0"""
        else:
            # response.new's payloads are the body stream, the trailers future
            # and the returned transmission future, in that order.
            types = f'wasi:http/types@{version}'
            intrinsics = f"""
  (import "{types}" "[future-new-1][static]response.new" (func $new (result i64)))
  (import "{types}" "[async-lower][future-write-1][static]response.new" (func $write (param i32 i32) (result i32)))
  (import "{types}" "[future-drop-readable-2][static]response.new" (func $drop (param i32)))
"""
            body = f"""
    (local $pair i64)
    local.get 0
    {call('http/types','[method]request.get-headers')}
    call $new local.tee $pair
    i64.const 32 i64.shr_u i32.wrap_i64
    i32.const 0 call $write drop
    i32.const 0 i32.const 0
    local.get $pair i32.wrap_i64 i32.const 32
    {call('http/types','[static]response.new')}
    i32.const 32 i32.load i32.const 204
    {call('http/types','[method]response.set-status-code')}
    if unreachable end
    i32.const 36 i32.load call $drop
    local.get 0
    {call('http/types','[resource-drop]request')}
    i32.const 0 i32.const 32 i32.load i32.const 0 i64.const 0
    i32.const 0 i32.const 0 i32.const 0 i32.const 0
    {finish('http/handler', 'handle')}
    i32.const 0"""

        # Added core imports shift the entrypoint, callback and allocator.
        extra = intrinsics.count('(import ')
        text = re.sub(r'(\(export ".*?" \(func )(\d+)\)',
                      lambda m: m[1] + str(int(m[2]) + extra) + ')', text)
        text = text.replace('  (memory (;0;) 0)', intrinsics + '  (memory (;0;) 1)')
        # The entrypoint completes by task.return without suspending. Keep
        # the callback trapping and allocate one page per fresh string/list.
        parts = text.split('\n    unreachable\n')
        require(len(parts) == 4, 'unexpected async callback module layout')
        allocator = '    i32.const 1 memory.grow i32.const 16 i32.shl\n'
        text = parts[0] + body + '\n' + parts[1] + '\n    unreachable\n' + parts[2] + allocator + parts[3]
        core = subprocess.check_output([tool, 'parse', '-'], input=text.encode())
        binary = output / f'{name}-{version}.wasm'
        subprocess.run([tool, 'component', 'new', '-', '-o', binary], input=core, check=True)
        subprocess.run([tool, 'validate', '--features', 'all', binary], check=True)
        fixture = REPO / 'test/fixtures/wasi_preview3' / binary.name
        require(binary.read_bytes() == fixture.read_bytes(), f'{binary.name} differs from upstream build')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--sources', required=True, type=Path)
    parser.add_argument('--wasm-tools', type=Path, default=REPO / '.toolchains/bin/wasm-tools')
    args = parser.parse_args()
    tool = args.wasm_tools.resolve()
    pinned = json.loads((REPO / 'tool/toolchain.lock.json').read_text())['wasm_tools']['version']
    require(subprocess.check_output([tool, '--version'], text=True).split()[1] == pinned,
            f'expected wasm-tools {pinned}')
    lock = json.loads((REPO / 'tool/wasi_preview3_contract.lock.json').read_text())
    root = args.sources.resolve()
    files = {path.relative_to(root).as_posix(): path.read_bytes()
             for path in sorted(root.glob('proposals/*/wit/*.wit'))}
    fingerprint = sha256()
    for path, data in files.items():
        fingerprint.update(path.encode() + b'\0' + sha256(data).digest())
    version = next((v for v, digest in lock['source_sets_sha256'].items()
                    if digest == fingerprint.hexdigest()), None)
    require(version, 'unexpected Preview3 WIT source set or file contents')
    contract = lock['wasi'] if version == '0.3.0' else lock['wasi_' + version.replace('.', '_')]
    part = (REPO / 'lib/src/wasi/component/standard_wit_preview3.dart').read_text()
    sources = re.findall(r"const String _wasi([A-Za-z]+)030Source = r'''(.*?)''';", part, re.S)
    with tempfile.TemporaryDirectory(prefix='wasd-preview3-') as temp:
        upstream = Path(temp) / 'upstream'
        embedded = Path(temp) / 'embedded'
        for path, data in files.items():
            name = path.split('/')[1]
            target = upstream if name == 'http' else upstream / 'deps' / name
            target.mkdir(parents=True, exist_ok=True)
            (target / Path(path).name).write_bytes(data)
        for member, source in sources:
            name = member.lower()
            target = embedded if name == 'http' else embedded / 'deps' / name
            target.mkdir(parents=True, exist_ok=True)
            data = source.replace('@0.3.0', '@' + version).encode()
            if 'normalized_sha256' in contract:
                require(sha256(data).hexdigest() == contract['normalized_sha256']['wasi:' + name],
                        f'embedded {name} digest changed')
            (target / (name + '.wit')).write_bytes(data)
        expected = declarations(tool, upstream, Path(temp) / 'raw')
        actual = declarations(tool, embedded, Path(temp) / 'derived')
        require(expected == actual, 'stable upstream and embedded declarations differ')
        graph = json.loads(run(tool, upstream, [], '--json'))
        derived = json.loads(run(tool, embedded, [], '--json'))
        require(worlds(graph) == worlds(derived), 'expanded world boundaries differ')
        require(set(worlds(graph)) == {w.replace('@0.3.0', '@' + version)
                                      for w in lock['wasi']['worlds']}, 'world inventory changed')
        check_guests(tool, upstream, version, Path(temp))
        print(json.dumps({
            'validated_guests': ['cli/command', 'http/service'],
            'version': version, 'commit': contract['commit'], 'wit_files': len(files),
            'packages': len(actual), 'worlds': len(graph['worlds']),
            'interfaces': len(graph['interfaces']),
            'functions': sum(len(i['functions']) for i in graph['interfaces']),
        }))


if __name__ == '__main__':
    main()
