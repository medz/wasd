import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/byte_reader.dart'
    as native_reader;
import 'package:wasd/src/wasm/features.dart' as native_features;
import 'package:wasd/src/wasm/backend/native/interpreter/module.dart'
    as native_module;
import 'package:wasd/src/wasm/backend/native/interpreter/runtime_function.dart'
    as native_runtime;
import 'package:wasd/src/wasm/backend/native/interpreter/value.dart'
    as native_value;
import 'package:wasd/src/wasm/backend/native/interpreter/validator.dart'
    as native_validator;
import 'package:wasd/src/wasm/backend/native/interpreter/vm.dart' as native_vm;
import 'package:wasd/wasm.dart';
import 'support/host_exception_fixtures.dart';
import 'support/wasm_fixtures.dart';

final _wasmBytes = simpleAddModuleBytes();
final _localSetTeeBytes = localSetTeeModuleBytes();
final _directCallBytes = directCallModuleBytes();
final _loopBranchBytes = loopBranchModuleBytes();
final _importedAndLocalGlobalBytes = importedAndLocalGlobalModuleBytes();
final _loopBackWithoutFunctionResultBytes =
    loopBackWithoutFunctionResultModuleBytes();
final _wasiStartBytes = wasiStartModuleBytes();
// run increments entries, calls host.op(41), then increments tail and adds one
// to the host result. Counters distinguish suspension from guest replay.
final _asyncHostValueBytes = base64Decode(
  'AGFzbQEAAAABCgJgAX8Bf2AAAX8CCwEEaG9zdAJvcAAAAwQDAQEBBgsCfwFBAAt/AUEACwcYAwNydW4AAQdlbnRyaWVzAAIEdGFpbAADCikDHQEBfyMAQQFqJABBKRAAIQAjAUEBaiQBIABBAWoLBAAjAAsEACMBCwArBG5hbWUBBQEAAm9wAgsBAQEABnJlc3VsdAcQAgAHZW50cmllcwEEdGFpbA==',
);
// run calls pause then op, before calls op then pause, ordinary only calls op.
// Each export increments tail only after both host calls return.
final _asyncHostMixedBytes = base64Decode(
  'AGFzbQEAAAABDANgAABgAX8AYAABfwIYAgRob3N0BXBhdXNlAAAEaG9zdAJvcAABAwYFAAAAAAIGBgF/AUEACwciBANydW4AAwZiZWZvcmUABAhvcmRpbmFyeQAFBHRhaWwABgovBQkAIwBBAWokAAsKABAAQSkQARACCwoAQSkQARAAEAILCABBKRABEAILBAAjAAsAJARuYW1lARQDAAVwYXVzZQECb3ACBmZpbmlzaAcHAQAEdGFpbA==',
);
// The core start calls ordinary h.op; the declared async h.pause stays unused.
final _syncStartWithAsyncImportBytes = base64Decode(
  'AGFzbQEAAAABCAJgAABgAAF/AhICAWgFcGF1c2UAAAFoAm9wAAADAwIAAQcKAQZhbnN3ZXIAAwgBAgoLAgQAEAELBABBKgsAGgRuYW1lARMDAAVwYXVzZQECb3ACBXN0YXJ0',
);
final _invalidBytes = Uint8List.fromList([0x00, 0x00, 0x00, 0x00]);

void main() {
  group('Interpreter u32 decoding', () {
    for (final (bytes, expected) in <(List<int>, int)>[
      ([0], 0),
      ([0x80, 0x80, 0x80, 0x80, 0], 0),
      ([0xff, 0xff, 0xff, 0xff, 0x0f], 4294967295),
    ]) {
      test('accepts in-range encoding $bytes', () {
        expect(
          native_reader.ByteReader(Uint8List.fromList(bytes)).readVarUint32(),
          expected,
        );
      });
    }
    for (final (bytes, expected) in <(List<int>, String)>[
      ([0xff, 0xff, 0xff, 0xff, 0x10], 'integer too large'),
      ([0x80, 0x80, 0x80, 0x80, 0x80, 0], 'integer representation too long'),
    ]) {
      test('distinguishes malformed cause: $expected', () {
        expect(
          () => native_reader.ByteReader(
            Uint8List.fromList(bytes),
          ).readVarUint32(),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains(expected),
            ),
          ),
        );
      });
    }
  });

  group('native GC type validation', () {
    const features = {native_features.CoreFeature.gc};

    native_module.WasmModule moduleWithSupertypes(List<int> supertypes) {
      // Two non-final empty structs followed by a child with the given parents.
      // Mirrors the frozen Core type-subtyping.wast multiple-supertypes case.
      final types = <int>[
        3,
        0x50,
        0,
        0x5f,
        0,
        0x50,
        0,
        0x5f,
        0,
        0x50,
        supertypes.length,
        ...supertypes,
        0x5f,
        0,
      ];
      return native_module.WasmModule.decode(
        Uint8List.fromList([
          0x00,
          0x61,
          0x73,
          0x6d,
          0x01,
          0x00,
          0x00,
          0x00,
          0x01,
          types.length,
          ...types,
        ]),
        features: features,
      );
    }

    for (final supertypes in <List<int>>[
      [],
      [0],
    ]) {
      test('accepts ${supertypes.length} supertype', () {
        final module = moduleWithSupertypes(supertypes);
        native_validator.WasmValidator.validateModule(module);
      });
    }

    test('rejects multiple supertypes after binary decoding', () {
      final module = moduleWithSupertypes([0, 1]);
      expect(module.types.last.superTypeIndices, [0, 1]);
      expect(
        () => native_validator.WasmValidator.validateModule(module),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('multiple supertypes'),
          ),
        ),
      );
    });
  });

  test(
    'invalid branch hints preserve the Core module and its metadata',
    () async {
      final bytes = invalidBranchHintModuleBytes();
      expect(WebAssembly.validate(bytes.buffer), isTrue);
      final instantiated = await WebAssembly.instantiate(bytes.buffer);
      for (final module in [
        instantiated.module,
        Module(bytes.buffer),
        Module.interpreted(bytes.buffer),
        await WebAssembly.compile(bytes.buffer),
        await WebAssembly.compileStreaming(Stream.value(bytes)),
      ]) {
        expect(
          Module.customSections(
            module,
            'metadata.code.branch_hint',
          ).single.asUint8List(),
          [1, 0, 1, 5, 1, 1],
        );
      }
    },
  );

  group('WebAssembly.validate', () {
    test('returns true for valid bytes', () {
      expect(WebAssembly.validate(_wasmBytes.buffer), isTrue);
    });

    test('returns false for invalid bytes', () {
      expect(WebAssembly.validate(_invalidBytes.buffer), isFalse);
    });
  });

  group('WebAssembly.compile', () {
    test('returns a Module', () async {
      final module = await WebAssembly.compile(_wasmBytes.buffer);
      expect(module, isA<Module>());
    });

    test('throws CompileError for invalid bytes', () async {
      await expectLater(
        WebAssembly.compile(_invalidBytes.buffer),
        throwsA(isA<CompileError>()),
      );
    });

    test('rejects loop back-edge without enclosing function result', () async {
      await expectLater(
        WebAssembly.compile(_loopBackWithoutFunctionResultBytes.buffer),
        throwsA(isA<CompileError>()),
      );
    });

    test('validates imported and local global index spaces', () async {
      final module = await WebAssembly.compile(
        _importedAndLocalGlobalBytes.buffer,
      );

      expect(Module.imports(module), hasLength(1));
      expect(Module.imports(module).single.kind, ImportExportKind.global);
      expect(Module.exports(module).single.name, 'sum_globals');
    });
  });

  group('Module static methods', () {
    late Module module;

    setUp(() async {
      module = await WebAssembly.compile(_wasmBytes.buffer);
    });

    test('imports() returns empty list', () {
      expect(Module.imports(module), isEmpty);
    });

    test('exports() returns memory and add', () {
      final exports = Module.exports(module);
      expect(exports, hasLength(2));

      final memory = exports.firstWhere((e) => e.name == 'memory');
      expect(memory.kind, ImportExportKind.memory);

      final add = exports.firstWhere((e) => e.name == 'add');
      expect(add.kind, ImportExportKind.function);
    });

    test('customSections() returns empty for unknown name', () {
      expect(Module.customSections(module, 'name'), isEmpty);
    });

    group('customSections()', () {
      late Module customModule;
      late Uint8List input;

      setUp(() async {
        final sections = <(String, List<int>)>[
          ('ascii', [1]),
          ('中文/🦋', [0x00, 0xff, 0x80, 0xef, 0xbb, 0xbf]),
          ('', [2]),
          ('\uFEFFascii', [3]),
          ('\uFEFF\uFEFF', [4]),
          ('nul\u0000name', [5]),
          ('é', [6]),
          ('e\u0301', [7]),
          ('\uFFFD', [8]),
          ('中文/🦋', []),
        ];
        final bytes = <int>[0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00];
        for (final (name, payload) in sections) {
          final nameBytes = utf8.encode(name);
          final section = [nameBytes.length, ...nameBytes, ...payload];
          bytes.addAll([0x00, section.length, ...section]);
        }
        input = Uint8List.fromList(bytes);
        customModule = await WebAssembly.compile(input.buffer);
      });

      test('returns UTF-8 named payloads in section order', () {
        expect(
          Module.customSections(
            customModule,
            '中文/🦋',
          ).map((b) => b.asUint8List()),
          [
            [0x00, 0xff, 0x80, 0xef, 0xbb, 0xbf],
            <int>[],
          ],
        );
      });

      test('preserves ASCII, empty, BOM, and NUL names', () {
        for (final (name, payload) in <(String, int)>[
          ('ascii', 1),
          ('', 2),
          ('\uFEFFascii', 3),
          ('\uFEFF\uFEFF', 4),
          ('nul\u0000name', 5),
        ]) {
          expect(
            Module.customSections(customModule, name).single.asUint8List(),
            [payload],
            reason: 'Custom section name: ${name.codeUnits}',
          );
        }
        expect(Module.customSections(customModule, 'nul'), isEmpty);
        expect(Module.customSections(customModule, 'missing'), isEmpty);
      });

      test('compares exact Unicode strings without aliases', () {
        for (final (name, payload) in <(String, int)>[
          ('é', 6),
          ('e\u0301', 7),
          ('\uFFFD', 8),
        ]) {
          expect(
            Module.customSections(customModule, name).single.asUint8List(),
            [payload],
          );
        }
        expect(Module.customSections(customModule, 'Ã©'), isEmpty);
        expect(Module.customSections(customModule, '\uD800'), isEmpty);
        expect(Module.customSections(customModule, '\uDC00'), isEmpty);
      });

      test('isolates compiled sections from input and returned buffers', () {
        input.fillRange(0, input.length, 0);
        final first = Module.customSections(customModule, '中文/🦋');
        expect(first, hasLength(2));
        first.first.asUint8List().fillRange(0, first.first.lengthInBytes, 0);

        expect(
          Module.customSections(customModule, '中文/🦋').first.asUint8List(),
          [0x00, 0xff, 0x80, 0xef, 0xbb, 0xbf],
        );
      });
    });
  });

  group('WebAssembly.instantiate', () {
    test('reuses code without sharing host callbacks or memory', () {
      // run stores h.f() in byte zero of the instance's exported memory.
      final module = Module(
        base64Decode(
          'AGFzbQEAAAABCAJgAAF/YAAAAgcBAWgBZgAAAwIBAQUDAQABBxACBm1lbW9yeQIAA3J1bgABCgsBCQBBABAAOgAACw==',
        ).buffer,
      );
      Instance create(int result) => Instance(module, {
        'h': {'f': ImportExportKind.function((_) => result)},
      });
      int byte(Instance instance) =>
          (instance.exports['memory']! as MemoryImportExportValue).ref.buffer
              .asUint8List()[0];
      final first = create(11);
      final second = create(22);
      for (final instance in [first, second]) {
        (instance.exports['run']! as FunctionImportExportValue).ref(const []);
      }
      expect([byte(first), byte(second)], [11, 22]);
    });

    test('returns a WebAssembly result', () async {
      final result = await WebAssembly.instantiate(_wasmBytes.buffer);
      expect(result.module, isA<Module>());
      expect(result.instance, isA<Instance>());
    });

    test('instance has add and memory exports', () async {
      final result = await WebAssembly.instantiate(_wasmBytes.buffer);
      final exports = result.instance.exports;
      expect(exports.containsKey('add'), isTrue);
      expect(exports.containsKey('memory'), isTrue);
    });

    test('throws CompileError for invalid bytes', () async {
      await expectLater(
        WebAssembly.instantiate(_invalidBytes.buffer),
        throwsA(isA<CompileError>()),
      );
    });
  });

  group('WebAssembly.instantiateModule', () {
    late Module module;

    setUp(() async {
      module = await WebAssembly.compile(_wasmBytes.buffer);
    });

    test('returns an Instance', () async {
      final instance = await WebAssembly.instantiateModule(module);
      expect(instance, isA<Instance>());
    });

    test('instance exports are consistent with module exports', () async {
      final instance = await WebAssembly.instantiateModule(module);
      final exports = instance.exports;
      final descriptors = Module.exports(module);

      for (final d in descriptors) {
        expect(
          exports.containsKey(d.name),
          isTrue,
          reason: 'missing export: ${d.name}',
        );
      }
    });
  });

  group('Host control flow', () {
    WasmFunction function(Instance instance, String name) =>
        (instance.exports[name]! as FunctionImportExportValue).ref;

    test('repeated host fields apply each declared result signature', () async {
      // host.both has (externref) -> externref and
      // (externref, i32) -> (externref, i32) in the same module.
      final bytes = base64Decode(
        'AGFzbQEAAAABEwNgAW8Bb2ACb38Cb39gAW8Cb38CGQIEaG9zdARib3RoAAAEaG9zdARib3RoAAEDAgECBwcBA3J1bgACCgwBCgAgABAAQSoQAQsAFwRuYW1lARACAAVmaXJzdAEGc2Vjb25k',
      );
      final marker = [Object()];
      final instance = Instance(Module(bytes.buffer), {
        'host': {
          'both': ImportExportKind.function((args) {
            if (args.length == 1) return args.single;
            expect(args.last, isA<int>());
            return args;
          }),
        },
      });
      final result = await Future<Object?>.sync(
        () => function(instance, 'run')([marker]),
      );
      expect(result, [same(marker), isA<int>().having((n) => n, 'value', 42)]);
    });

    test('a multi-value callback can return a list as an externref', () async {
      // run forwards its argument to host.pair (externref) -> (externref, i64).
      final bytes = base64Decode(
        'AGFzbQEAAAABBwFgAW8Cb34CDQEEaG9zdARwYWlyAAADAgEABwcBA3J1bgABCggBBgAgABAACwAOBG5hbWUBBwEABHBhaXI=',
      );
      final marker = <Object?>[null, Object()];
      final number = BigInt.one << 60;
      final instance = Instance(Module(bytes.buffer), {
        'host': {
          'pair': ImportExportKind.function(
            (args) async => [args.single, number],
          ),
        },
      });
      final result = await Future<Object?>.sync(
        () => function(instance, 'run')([marker]),
      );
      expect(result, [same(marker), number]);
    });

    test('host imports receive every argument including trailing nulls', () {
      // run calls host.receive with i32 values 1..17 and a null externref.
      final bytes = base64Decode(
        'AGFzbQEAAAABGwJgEn9/f39/f39/f39/f39/f39/bwF/YAABfwIQAQRob3N0B3JlY2VpdmUAAAMCAQEHBwEDcnVuAAEKKgEoAEEBQQJBA0EEQQVBBkEHQQhBCUEKQQtBDEENQQ5BD0EQQRHQbxAACwARBG5hbWUBCgEAB3JlY2VpdmU=',
      );
      late List<Object?> received;
      final instance = Instance(Module(bytes.buffer), {
        'host': {
          'receive': ImportExportKind.function((args) {
            received = args;
            return args.length;
          }),
        },
      });
      expect(function(instance, 'run')([]), 18);
      expect(received, [for (var i = 1; i <= 17; i++) i, null]);
    });

    test('only declared import names can provide host functions', () {
      // (import "env" "toString" (func (result i32))) (export "run" (func 0))
      final module = Module(
        base64Decode(
          'AGFzbQEAAAABBQFgAAF/AhABA2Vudgh0b1N0cmluZwAABwcBA3J1bgAA',
        ).buffer,
      );
      expect(
        () => Instance(module, const {'env': {}}),
        throwsA(isA<LinkError>()),
      );
      final instance = Instance(module, {
        'env': {
          'toString': ImportExportKind.function((_) => 42),
          'unused': ImportExportKind.memory(
            WasmStore().memory(const MemoryDescriptor(initial: 0)),
          ),
        },
      });
      expect(function(instance, 'run')([]), 42);
    });

    for (final creation in ['Instance', 'bytes', 'module', 'streaming']) {
      test('awaits pending typed host results through $creation', () async {
        final pending = Completer<int>();
        addTearDown(() {
          if (!pending.isCompleted) pending.complete(41);
        });
        var calls = 0;
        final imports = {
          'host': {
            'op': ImportExportKind.function((args) async {
              calls++;
              expect(args, [41]);
              return await pending.future;
            }),
          },
        };
        final bytes = _asyncHostValueBytes;
        final instance = switch (creation) {
          'Instance' => Instance(Module(bytes.buffer), imports),
          'module' => await WebAssembly.instantiateModule(
            await WebAssembly.compile(bytes.buffer),
            imports,
          ),
          'streaming' => (await WebAssembly.instantiateStreaming(
            Stream.fromIterable([bytes.sublist(0, 11), bytes.sublist(11)]),
            imports,
          )).instance,
          _ => (await WebAssembly.instantiate(bytes.buffer, imports)).instance,
        };
        final result = function(instance, 'run')(const []);
        expect(result, isA<Future<Object?>>());
        await Future<void>.delayed(Duration.zero);
        expect(calls, 1);
        expect(
          await (function(instance, 'entries')(const []) as Future<Object?>),
          1,
        );
        expect(
          await (function(instance, 'tail')(const []) as Future<Object?>),
          0,
        );
        pending.complete(41);
        expect(await (result as Future<Object?>), 42);
        expect(calls, 1);
        expect(
          await (function(instance, 'entries')(const []) as Future<Object?>),
          1,
        );
        expect(
          await (function(instance, 'tail')(const []) as Future<Object?>),
          1,
        );
      });
    }

    test('keeps ordinary synchronous host results synchronous', () {
      final instance = Instance(Module(_asyncHostValueBytes.buffer), {
        'host': {'op': ImportExportKind.function((args) => args.single)},
      });
      expect(function(instance, 'run')(const []), 42);
      expect(function(instance, 'entries')(const []), 1);
      expect(function(instance, 'tail')(const []), 1);
    });

    test('unused async bindings do not change synchronous exports', () async {
      final instance = (await WebAssembly.instantiate(_wasmBytes.buffer, {
        'unused': {'callback': ImportExportKind.function((_) async => 1)},
      })).instance;
      expect(function(instance, 'add')([20, 22]), 42);
    });

    test('start cannot launch an asynchronous host callback', () async {
      var calls = 0;
      final bytes = hostExceptionFixture('host_start');
      final module = Module(bytes.buffer);
      final imports = {
        'host': {
          'tick': ImportExportKind.function((_) async {
            calls++;
            return null;
          }),
        },
      };
      for (final create in <Object? Function()>[
        () => Instance(module, imports),
        () => WebAssembly.instantiateModule(module, imports),
        () => WebAssembly.instantiate(bytes.buffer, imports),
        () => WebAssembly.instantiateStreaming(Stream.value(bytes), imports),
      ]) {
        await expectLater(Future<Object?>.sync(create), throwsA(anything));
        expect(calls, 0);
      }
    });

    for (final controlFlow in [false, true]) {
      test(
        'synchronous start retains host error controlFlow=$controlFlow',
        () async {
          final bytes = _syncStartWithAsyncImportBytes;
          final module = Module(bytes.buffer);
          var calls = 0;
          var asyncCalls = 0;
          final marker = controlFlow
              ? _TestHostControlFlowException()
              : StateError('synchronous start host marker');
          final stack = StackTrace.fromString('synchronous-start-host-stack');
          Never failStart(List<Object?> _) {
            calls++;
            Error.throwWithStackTrace(marker, stack);
          }

          final imports = {
            'h': {
              'pause': ImportExportKind.function((_) async {
                asyncCalls++;
                return null;
              }),
              'op': ImportExportKind.function(failStart),
            },
          };
          for (final create in <Object? Function()>[
            () => Instance(module, imports),
            () => WebAssembly.instantiateModule(module, imports),
            () => WebAssembly.instantiate(bytes.buffer, imports),
            () =>
                WebAssembly.instantiateStreaming(Stream.value(bytes), imports),
          ]) {
            calls = 0;
            try {
              await Future<Object?>.sync(create);
              fail('Expected the original start host error.');
            } catch (error, sourceStack) {
              expect(error, same(marker));
              expect('$sourceStack', contains('synchronous-start-host-stack'));
            }
            expect(calls, 1);
            expect(asyncCalls, 0);
          }
        },
      );
    }

    for (final futureOr in [false, true]) {
      test('rejects erased Future without replay futureOr=$futureOr', () async {
        var calls = 0;
        final pending = Completer<Object?>();
        addTearDown(() {
          if (!pending.isCompleted) pending.complete(null);
        });
        Object? erased(List<Object?> _) {
          calls++;
          return pending.future;
        }

        FutureOr<Object?> union(List<Object?> _) => erased(const []);
        final instance = Instance(Module(_asyncHostValueBytes.buffer), {
          'host': {'op': ImportExportKind.function(futureOr ? union : erased)},
        });
        final failure = expectLater(
          Future<Object?>.sync(() => function(instance, 'run')(const [])),
          throwsA(
            isA<UnsupportedError>().having(
              (error) => error.message,
              'message',
              contains('async => await'),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        pending.completeError(StateError('observed erased Future'));
        await failure;
        expect(calls, 1);
        expect(function(instance, 'entries')(const []), 1);
        expect(function(instance, 'tail')(const []), 0);
      });
    }

    for (final name in ['run', 'before', 'ordinary']) {
      test('rejects erased Future in async instance export $name', () async {
        var calls = 0;
        final pending = Completer<Object?>();
        addTearDown(() {
          if (!pending.isCompleted) pending.complete(null);
        });
        Object? erased(List<Object?> _) {
          calls++;
          return pending.future;
        }

        final instance = Instance(Module(_asyncHostMixedBytes.buffer), {
          'host': {
            'pause': ImportExportKind.function((_) async => null),
            'op': ImportExportKind.function(erased),
          },
        });
        final failure = expectLater(
          Future<Object?>.sync(() => function(instance, name)(const [])),
          throwsA(isA<UnsupportedError>()),
        );
        await Future<void>.delayed(Duration.zero);
        pending.completeError(StateError('observed mixed erased Future'));
        await failure;
        expect(calls, 1);
        expect(
          await (function(instance, 'tail')(const []) as Future<Object?>),
          0,
        );
      });
    }

    test('preserves a synchronous host failure after suspension', () async {
      final marker = _TestHostControlFlowException();
      final pause = Completer<void>();
      addTearDown(() {
        if (!pause.isCompleted) pause.complete();
      });
      var calls = 0;
      final instance = Instance(Module(_asyncHostMixedBytes.buffer), {
        'host': {
          'pause': ImportExportKind.function((_) => pause.future),
          'op': ImportExportKind.function((_) {
            calls++;
            throw marker;
          }),
        },
      });
      final failure = expectLater(
        Future<Object?>.sync(() => function(instance, 'run')(const [])),
        throwsA(same(marker)),
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      expect(
        await (function(instance, 'tail')(const []) as Future<Object?>),
        0,
      );
      pause.complete();
      await failure;
      expect(calls, 1);
      expect(
        await (function(instance, 'tail')(const []) as Future<Object?>),
        0,
      );
    });

    for (final name in ['run', 'before', 'ordinary']) {
      test('preserves host error and stack in async export $name', () async {
        final marker = StateError('ordinary synchronous host error');
        final stack = StackTrace.fromString('original-host-stack-$name');
        var calls = 0;
        final instance = Instance(Module(_asyncHostMixedBytes.buffer), {
          'host': {
            'pause': ImportExportKind.function((_) async => null),
            'op': ImportExportKind.function((_) {
              calls++;
              Error.throwWithStackTrace(marker, stack);
            }),
          },
        });
        try {
          await (function(instance, name)(const []) as Future<Object?>);
          fail('Expected the original host error.');
        } catch (error, sourceStack) {
          expect(error, same(marker));
          expect('$sourceStack', contains('original-host-stack-$name'));
        }
        expect(calls, 1);
        expect(
          await (function(instance, 'tail')(const []) as Future<Object?>),
          0,
        );
      });
    }

    test('keeps concurrent asynchronous failure identities separate', () async {
      final first = Completer<int>();
      final second = Completer<int>();
      addTearDown(() {
        if (!first.isCompleted) first.complete(41);
        if (!second.isCompleted) second.complete(41);
      });
      var calls = 0;
      final instance = Instance(Module(_asyncHostValueBytes.buffer), {
        'host': {
          'op': ImportExportKind.function(
            (_) => (++calls == 1 ? first : second).future,
          ),
        },
      });
      final a = StateError('first asynchronous call');
      final b = _TestHostControlFlowException();
      final one = expectLater(
        Future<Object?>.sync(() => function(instance, 'run')(const [])),
        throwsA(same(a)),
      );
      final two = expectLater(
        Future<Object?>.sync(() => function(instance, 'run')(const [])),
        throwsA(same(b)),
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
      second.completeError(b);
      await two;
      first.completeError(a);
      await one;
      expect(
        await (function(instance, 'entries')(const []) as Future<Object?>),
        2,
      );
      expect(
        await (function(instance, 'tail')(const []) as Future<Object?>),
        0,
      );
    });

    test('preserves synchronous host control-flow exceptions', () async {
      final marker = _TestHostControlFlowException();
      final result = await WebAssembly.instantiate(_wasiStartBytes.buffer, {
        'wasi_snapshot_preview1': {
          'proc_exit': ImportExportKind.function((_) => throw marker),
        },
      });
      final start =
          (result.instance.exports['_start']! as FunctionImportExportValue).ref;

      expect(() => start(const []), throwsA(same(marker)));
    });

    test('preserves async host control-flow exceptions', () async {
      final marker = _TestHostControlFlowException();
      final result = await WebAssembly.instantiate(_wasiStartBytes.buffer, {
        'wasi_snapshot_preview1': {
          'proc_exit': ImportExportKind.function((_) async => throw marker),
        },
      });
      final start =
          (result.instance.exports['_start']! as FunctionImportExportValue).ref;

      await expectLater(
        Future<Object?>.sync(() => start(const [])),
        throwsA(same(marker)),
      );
    });
  });

  test('standalone Core trap leaves its instance callable', () async {
    final bytes = base64Decode(
      'AGFzbQEAAAABBgFgAX8BfwMCAQAHCQEFcHJvYmUAAAoMAQoAIAAEQAALQSoL',
    );
    final result = await WebAssembly.instantiate(bytes.buffer);
    final probe =
        (result.instance.exports['probe']! as FunctionImportExportValue).ref;
    await expectLater(
      Future<Object?>.sync(() => probe([1])),
      throwsA(anything),
    );
    expect(probe([0]), 42);
  });

  group('Instance exports', () {
    late Instance instance;

    setUp(() async {
      final result = await WebAssembly.instantiate(_wasmBytes.buffer);
      instance = result.instance;
    });

    group('add function', () {
      late Function addFn;

      setUp(() {
        addFn = (instance.exports['add']! as FunctionImportExportValue).ref;
      });

      test('2 + 3 = 5', () {
        expect(addFn([2, 3]), 5);
      });

      test('0 + 0 = 0', () {
        expect(addFn([0, 0]), 0);
      });

      test('large values', () {
        expect(addFn([1000000, 2000000]), 3000000);
      });
    });

    group('memory export', () {
      late Memory memory;

      setUp(() {
        memory = (instance.exports['memory']! as MemoryImportExportValue).ref;
      });

      test('initial buffer size is 1 page (64 KiB)', () {
        expect(memory.buffer.lengthInBytes, 65536);
      });

      test('grow increases buffer size', () {
        final prev = memory.grow(1);
        expect(prev, 1); // previous page count
        expect(memory.buffer.lengthInBytes, 65536 * 2);
      });

      test('grow by zero keeps memory size', () {
        final prev = memory.grow(0);
        expect(prev, 1);
        expect(memory.buffer.lengthInBytes, 65536);
      });
    });
  });

  group('Host-created memory and tables', () {
    test('memory can omit maximum pages', () {
      final memory = Memory(const MemoryDescriptor(initial: 1));

      expect(memory.buffer.lengthInBytes, 65536);
      expect(memory.grow(0), 1);
    });

    test('table can omit maximum elements', () {
      final table = Table(
        const TableDescriptor<ExternRef, Object?>(TableKind.externref, 1),
      );

      expect(table.length, 1);
      expect(table.get(0), isNull);
      expect(table.grow(1), 1);
      expect(table.length, 2);
    });
  });

  group('Interpreter local ops', () {
    late Instance instance;

    setUp(() async {
      final result = await WebAssembly.instantiate(_localSetTeeBytes.buffer);
      instance = result.instance;
    });

    test('local.tee keeps the value on stack and writes the local', () {
      final fn =
          (instance.exports['tee_add']! as FunctionImportExportValue).ref;
      expect(fn([5]), 17);
      expect(fn([-3]), 1);
    });

    test('local.set writes the local without leaving an extra stack value', () {
      final fn =
          (instance.exports['set_add']! as FunctionImportExportValue).ref;
      expect(fn([5]), 12);
      expect(fn([-3]), 4);
    });
  });

  group('Interpreter direct call ops', () {
    late Instance instance;

    setUp(() async {
      final result = await WebAssembly.instantiate(_directCallBytes.buffer);
      instance = result.instance;
    });

    test('call executes the direct callee with correct results', () {
      final inc = (instance.exports['inc']! as FunctionImportExportValue).ref;
      final callTwice =
          (instance.exports['call_twice']! as FunctionImportExportValue).ref;

      expect(inc([0]), 1);
      expect(inc([41]), 42);
      expect(callTwice([0]), 2);
      expect(callTwice([41]), 43);
      expect(callTwice([-2]), 0);
    });
  });

  group('Interpreter loop and branch ops', () {
    late Instance instance;

    setUp(() async {
      final result = await WebAssembly.instantiate(_loopBranchBytes.buffer);
      instance = result.instance;
    });

    test('loop_count preserves block and loop branch semantics', () {
      final loopCount =
          (instance.exports['loop_count']! as FunctionImportExportValue).ref;

      expect(loopCount([0]), 0);
      expect(loopCount([1]), 1);
      expect(loopCount([5]), 5);
      expect(loopCount([10]), 10);
    });
  });

  group('Interpreter function references', () {
    test('dispatches a reference to its asynchronous host binding', () async {
      var invocationCount = 0;
      final target = _hostFunctionVm(
        (_) => 0,
        asyncCallback: (args) async {
          invocationCount++;
          return (args.single as int) + 1;
        },
      );

      expect(target.vm.functionRefMatchesType(target.reference, 0), isTrue);
      expect(target.vm.functionRefMatchesType(-1, 0), isFalse);
      final result = await target.vm.invokeFunctionRefAsync(
        target.reference,
        <native_value.WasmValue>[native_value.WasmValue.i32(41)],
        depth: 3,
        force: true,
      );

      expect(result.single.asI32(), 42);
      expect(invocationCount, 1);
    });

    test('delivers function-reference failures through futures', () async {
      final target = _hostFunctionVm(
        (_) => throw StateError('synchronous host failure'),
      );
      late Future<List<native_value.WasmValue>> invalidReference;
      late Future<List<native_value.WasmValue>> executionFailure;

      expect(
        () => invalidReference = target.vm.invokeFunctionRefAsync(
          -1,
          const <native_value.WasmValue>[],
          depth: 0,
          force: false,
        ),
        returnsNormally,
      );
      await expectLater(invalidReference, throwsStateError);

      expect(
        () => executionFailure = target.vm.invokeFunctionRefAsync(
          target.reference,
          [native_value.WasmValue.i32(0)],
          depth: 0,
          force: false,
        ),
        returnsNormally,
      );

      await expectLater(
        executionFailure,
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'synchronous host failure',
          ),
        ),
      );
    });
  });

  group('WebAssembly.compileStreaming', () {
    test('compiles from a stream', () async {
      final stream = Stream.value(_wasmBytes.toList());
      final module = await WebAssembly.compileStreaming(stream);
      expect(module, isA<Module>());
    });

    test('the producer can reuse a buffer after each chunk', () async {
      Stream<Uint8List> chunks() async* {
        final buffer = Uint8List(1);
        for (final byte in _wasmBytes) {
          buffer[0] = byte;
          yield buffer;
        }
      }

      final module = await WebAssembly.compileStreaming(chunks());
      expect(Module.exports(module), hasLength(2));
    });

    test(
      'a source failure cancels the stream and preserves the error',
      () async {
        final error = StateError('read failed');
        final source = StreamController<List<int>>()..addError(error);
        addTearDown(source.close);
        await expectLater(
          WebAssembly.compileStreaming(source.stream),
          throwsA(same(error)),
        );
        expect(source.hasListener, isFalse);
      },
    );
  });

  group('WebAssembly.instantiateStreaming', () {
    test('instantiates only the selected bytes of a single view', () async {
      final padded = Uint8List(_wasmBytes.length + 2)..setAll(1, _wasmBytes);
      final view = Uint8List.sublistView(padded, 1, padded.length - 1);
      final result = await WebAssembly.instantiateStreaming(Stream.value(view));
      expect(result.instance.exports.containsKey('add'), isTrue);
    });
  });
}

final class _TestHostControlFlowException
    implements WasmHostControlFlowException {}

({native_vm.WasmVm vm, native_vm.WasmFunctionReference reference})
_hostFunctionVm(
  Object? Function(List<Object?> args) callback, {
  Future<Object?> Function(List<Object?> args)? asyncCallback,
}) {
  const type = native_module.WasmFunctionType(
    params: <native_module.WasmValueType>[native_module.WasmValueType.i32],
    results: <native_module.WasmValueType>[native_module.WasmValueType.i32],
    kind: native_module.WasmCompositeTypeKind.function,
  );
  final functions = native_vm.WasmFunctionSpace();
  final vm = native_vm.WasmVm(
    functions: <native_runtime.RuntimeFunction>[
      native_runtime.HostRuntimeFunction(
        type: type,
        declaredTypeIndex: 0,
        callback: callback,
        asyncCallback: asyncCallback,
      ),
    ],
    types: const <native_module.WasmFunctionType>[type],
    tagTypes: const <native_module.WasmFunctionType>[],
    tagNominalTypeKeys: const <String>[],
    tables: const [],
    memories: const [],
    globals: const [],
    functionRefs: functions,
    dataSegments: const <Uint8List?>[],
    elementSegments: const <List<Object?>?>[],
  );
  return (vm: vm, reference: functions[0]);
}
