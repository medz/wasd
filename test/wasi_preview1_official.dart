// Run explicitly after checking out the frozen inputs into build/wasi-preview1.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:wasd/wasd.dart';

import '../tool/src/wasi_contract.dart';
import 'support/fixture.dart';
import 'support/runtime_environment.dart';

Future<void> main() async {
  final contract = decodeContract(
    WasiTarget.preview1,
    await readFixture(WasiTarget.preview1.path),
  );
  final inventory = contract['testsuite'] as Map;
  final inputs = <String, String>{
    for (final entry in inventory['inputs'] as List)
      entry['path'] as String: entry['sha256'] as String,
  };

  Future<Uint8List> load(String path) async {
    final bytes = await readFixture('build/wasi-preview1/$path');
    if (sha256.convert(bytes).toString() != inputs[path]) {
      throw StateError('Unexpected fixture content: $path');
    }
    return bytes;
  }

  final data = <String, Uint8List>{};
  for (final path in inputs.keys) {
    if (!path.endsWith('.wasm')) data[path] = await load(path);
  }
  for (final suite in inventory['suites'] as List) {
    final path = suite['path'] as String;
    for (final name in suite['cases'] as List) {
      final stem = '$path/$name';
      final settings = data['$stem.json'];
      final config = settings == null
          ? <String, dynamic>{}
          : jsonDecode(utf8.decode(settings)) as Map<String, dynamic>;
      final root = config['root'] as String?;
      final prefix = '$path/$root/';
      final files = {
        if (root != null)
          for (final file in data.entries)
            if (file.key.startsWith(prefix))
              '/${file.key.substring(prefix.length)}': file.value,
      };

      group('${suite['name']} $name', () {
        late final Uint8List bytes;
        setUpAll(() async {
          bytes = await load('$stem.wasm');
        });
        for (final engine in [
          'interpreter',
          if (!hasDartIoRuntime) 'WebAssembly',
        ]) {
          test(engine, () {
            final output = BytesBuilder();
            final errors = BytesBuilder();
            final wasi = WASI.preview1(
              args: [
                '$stem.wasm',
                ...List<String>.from(config['args'] ?? const []),
              ],
              env: Map<String, String>.from(config['env'] ?? const {}),
              preopens: {if (root != null) '/': null},
              files: files,
              stdoutSink: output.add,
              stderrSink: errors.add,
            );
            final module = engine == 'interpreter'
                ? Module.interpreted(bytes.buffer)
                : Module(bytes.buffer);
            final int code;
            try {
              code = wasi.start(Instance(module, wasi.imports));
            } catch (_) {
              print(utf8.decode(errors.toBytes(), allowMalformed: true));
              rethrow;
            }
            expect(
              code,
              config['exit_code'] ?? 0,
              reason: utf8.decode(errors.toBytes(), allowMalformed: true),
            );
            if (config.containsKey('stdout')) {
              expect(output.toBytes(), utf8.encode(config['stdout'] as String));
            }
            if (config.containsKey('stderr')) {
              expect(errors.toBytes(), utf8.encode(config['stderr'] as String));
            }
          });
        }
      });
    }
  }
}
