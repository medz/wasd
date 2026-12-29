// Compile to a native executable for before/after comparisons. Every round
// performs the same number of calls and checks its results outside the timer.
import 'dart:convert';

import 'package:wasd/wasm.dart';

import '../test/support/wasm_fixtures.dart';

WasmFunction _export(Instance instance, String name) =>
    (instance.exports[name]! as FunctionImportExportValue).ref;

Future<void> main() async {
  final calls = Module(directCallModuleBytes().buffer);
  final direct = _export(Instance(calls), 'call_twice');
  final loop = _export(
    Instance(Module(loopBranchModuleBytes().buffer)),
    'loop_count',
  );
  // (import "h" "f" (func (result i32))) (func (export "run") (result i32) call 0)
  final host = Module(
    base64Decode(
      'AGFzbQEAAAABBQFgAAF/AgcBAWgBZgAAAwIBAAcHAQNydW4AAQoGAQQAEAAL',
    ).buffer,
  );
  final run = _export(
    Instance(host, {
      'h': {'f': ImportExportKind.function((_) async => 42)},
    }),
    'run',
  );
  const iterations = 10000;
  for (var round = 0; round <= 5; round++) {
    final samples = <String, int>{};
    final watch = Stopwatch();
    void finish(String name, int result, int expected) {
      watch.stop();
      if (result != expected) throw StateError('$name returned $result');
      samples[name] = watch.elapsedMicroseconds;
      watch.reset();
    }

    var sum = 0;
    watch.start();
    for (var i = 0; i < iterations; i++) {
      sum += Instance(calls).exports.length;
    }
    finish('instantiate', sum, iterations * 2);
    sum = 0;
    watch.start();
    for (var i = 0; i < iterations * 5; i++) {
      sum += direct(const [40]) as int;
    }
    finish('direct', sum, iterations * 5 * 42);
    sum = 0;
    watch.start();
    for (var i = 0; i < iterations; i++) {
      sum += loop(const [100]) as int;
    }
    finish('loop', sum, iterations * 100);
    sum = 0;
    watch.start();
    for (var i = 0; i < iterations; i++) {
      sum += await (run(const []) as Future<Object?>) as int;
    }
    finish('async', sum, iterations * 42);
    if (round > 0) print(jsonEncode(samples));
  }
}
