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
        print(json.dumps({
            'version': version, 'commit': contract['commit'], 'wit_files': len(files),
            'packages': len(actual), 'worlds': len(graph['worlds']),
            'interfaces': len(graph['interfaces']),
            'functions': sum(len(i['functions']) for i in graph['interfaces']),
        }))


if __name__ == '__main__':
    main()
