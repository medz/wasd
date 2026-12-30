import 'package:wasd/wasi.dart';
import 'package:wasd/wasm.dart';

import 'support/wasm_fixtures.dart';

/// Reads input.txt through a real preopen into interpreter-owned memory.
int readPreopen(String path) {
  final host = WASI.preview1(preopens: {'/': path});
  final module = Module.interpreted(wasiReadPreopenFileModuleBytes().buffer);
  return host.start(Instance(module, host.imports));
}

void main() {
  final status = readPreopen('preopen');
  if (status != 0) throw StateError('preopen read failed with exit $status');
  print('Preview1 preopen read passed');
}
