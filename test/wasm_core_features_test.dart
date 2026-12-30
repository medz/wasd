import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/wasm.dart';

import 'support/core_multi_memory_fixtures.dart';
import 'support/host_tag_fixtures.dart';
import 'support/runtime_environment.dart';
import 'support/wasm_fixtures.dart';

void main() {
  test('proposal encodings require their own interpreter feature', () {
    for (final entry in const {
      'single byte pages':
          'AGFzbQEAAAABBQFgAAF/AwIBAAUFAQkDBgAHEAIFYnl0ZXMCAARncm93AAAKCAEGAEEBQAAL',
      'explicit 64 KiB pages': 'AGFzbQEAAAAFBQEJAQQQBwkBBWJ5dGVzAgA=',
      'wide integer multiplication':
          'AGFzbQEAAAABBwFgAn5+AX4DAgEABwgBBHdpZGUAAAoLAQkAIAAgAfwWfAs=',
      'shared memory definition': 'AGFzbQEAAAAFBAEDAQEHBwEDbWVtAgA=',
      'shared memory import': 'AGFzbQEAAAACCQEBeAF5AgMBAQ==',
    }.entries) {
      expect(
        () => Module.interpreted(base64Decode(entry.value).buffer),
        throwsA(isA<CompileError>()),
        reason: entry.key,
      );
    }
  });

  test('explicit custom page sizes validate and grow in declared pages', () {
    Module compile(String data) => Module.interpreted(
      base64Decode(data).buffer,
      features: {CoreFeature.customPageSizes},
    );
    for (final data in [
      'AGFzbQEAAAAFBQEJAQQB',
      'AGFzbQEAAAACCgEBeAF5AgkBAQI=',
    ]) {
      expect(() => compile(data), throwsA(isA<CompileError>()));
    }
    final instance = Instance(
      compile(
        'AGFzbQEAAAABBQFgAAF/AwIBAAUFAQkDBgAHEAIFYnl0ZXMCAARncm93AAAKCAEGAEEBQAAL',
      ),
    );
    final memory = (instance.exports['bytes']! as MemoryImportExportValue).ref;
    expect(memory.buffer.lengthInBytes, 3);
    expect((instance.exports['grow']! as FunctionImportExportValue).ref([]), 3);
    expect(memory.buffer.lengthInBytes, 4);
  });

  test('wide integer products keep both halves on the operand stack', () {
    Module compile(String data) => Module.interpreted(
      base64Decode(data).buffer,
      features: {CoreFeature.wideArithmetic},
    );
    expect(
      () => compile('AGFzbQEAAAABBAFgAAADAgEACg8BDQACQEEBQgH8FhoaCws='),
      throwsA(isA<CompileError>()),
    );
    final instance = Instance(
      compile('AGFzbQEAAAABBwFgAn5+AX4DAgEABwgBBHdpZGUAAAoLAQkAIAAgAfwWfAs='),
    );
    final wide = (instance.exports['wide']! as FunctionImportExportValue).ref;
    // (2^64 - 1) * 2 has a high word of 1 and a low word of -2.
    expect(wide([-BigInt.one, BigInt.two]), -1);
  });

  test('function validation checks the entire typed stack', () {
    Module compile(String bytes) => Module.interpreted(
      base64Decode(bytes).buffer,
      features: {CoreFeature.gc},
    );

    for (final entry in const {
      'funcref assigned to i32 local':
          'AGFzbQEAAAABBQFgAX8AAwIBAAoIAQYA0HAhAAs=',
      'typed select ignores f64 annotation':
          'AGFzbQEAAAABBAFgAAADAgEACg4BDABBAUECQQAcAXwaCw==',
      'typed select has two results':
          'AGFzbQEAAAABBAFgAAADAgEACg8BDQBBAUECQQAcAnx/Ggs=',
      'numeric mismatch after ref.i31':
          'AGFzbQEAAAABBAFgAAADAgEAChABDgBBAvscGkMAAEBAUBoL',
      'wrong initializer in a nested array.new':
          'AGFzbQEAAAABBwJefwBgAAADAgEBChYBFAACQEQAAAAAAADwP0EA+wYAGgsL',
      'ref.test with unknown heap type':
          'AGFzbQEAAAABBAFgAAADAgEACgoBCADQbvsUFBoL',
      'cast between function and GC reference':
          'AGFzbQEAAAABBAFgAAADAgEACgoBCADQcPsWbhoL',
      'br_if fallthrough drops its result':
          'AGFzbQEAAAABBQFgAAF/AwIBAAoOAQwAAn9BAkEBDQAaCws=',
      'br_table must satisfy every destination':
          'AGFzbQEAAAABBQFgAAF9AwIBAAoVARMAAn9BAEEBDgEAAQsaQwAAAEAL',
      'implicit else leaves an extra parameter':
          'AGFzbQEAAAABCAJgAABgAX8AAwIBAAoMAQoAQQFBAQQBGgsL',
      'struct.new_default with non-nullable field':
          'AGFzbQEAAAABCQJfAWRwAGAAAAMCAQEKCAEGAPsBABoL',
      'wrong field above unreachable stack bottom':
          'AGFzbQEAAAABCAJfAX8AYAAAAwIBAQoSARAAAEQAAAAAAADwP/sAABoL',
    }.entries) {
      expect(
        () => compile(entry.value),
        throwsA(isA<CompileError>()),
        reason: entry.key,
      );
    }

    for (final entry in const {
      'typed select with i31ref and structref':
          'AGFzbQEAAAABBQFgAAFuAwIBAAoNAQsA0GzQa0EAHAFuCw==',
      'unreachable supplies a missing result prefix':
          'AGFzbQEAAAABBgFgAAJ/fgMCAQAKBwEFAABCAQs=',
      'non-null input to any.convert_extern':
          'AGFzbQEAAAABCAFgAWRvAWRuAwIBAAoIAQYAIAD7Ggs=',
      'nullref satisfies both array and struct labels':
          'AGFzbQEAAAABBQFgAAFqAwIBAAoSARAAAmvQcUEADgEAAQsa0HEL',
      'array.copy to a wider reference field':
          'AGFzbQEAAAABDgNebQFebAFgAmQAZAEAAwIBAgoSARAAIABBACABQQBBAfsRAAEL',
      'implicit else widens the parameter type':
          'AGFzbQEAAAABCgJgAAFuYAFsAW4DAgEACgsBCQDQbEEBBAELCw==',
    }.entries) {
      expect(() => compile(entry.value), returnsNormally, reason: entry.key);
    }
  });

  test('Core types use distinct value, reference and heap encodings', () {
    for (final entry in const {
      'function type in a value slot': 'AGFzbQEAAAABBQFgAWAA',
      'reserved abstract type': 'AGFzbQEAAAABBQFgAXUA',
      'reserved table type': 'AGFzbQEAAAAEBAFlAAE=',
      'reserved ref.null heap type': 'AGFzbQEAAAABBAFgAAADAgEACgcBBQDQZhoL',
      'reserved heap prefix': 'AGFzbQEAAAABBAFgAAADAgEACggBBgDQYQAaCw==',
      'reserved initializer heap type': 'AGFzbQEAAAAGBgFpANBoCw==',
      'overlong abstract type': 'AGFzbQEAAAABBAFgAAADAgEACggBBgDQ8H8aCw==',
      'exact type without custom descriptors': 'AGFzbQEAAAABBwFgAWNiAAA=',
      'exact ref.null without custom descriptors':
          'AGFzbQEAAAABBAFgAAADAgEACggBBgDQYgAaCw==',
    }.entries) {
      expect(
        () => Module.interpreted(
          base64Decode(entry.value).buffer,
          features: {CoreFeature.gc, CoreFeature.exceptionHandling},
        ),
        throwsA(isA<CompileError>()),
        reason: entry.key,
      );
    }
    // Non-negative s33 indices can use a longer encoding.
    Module.interpreted(
      base64Decode('AGFzbQEAAAABBAFgAAADAgEACggBBgDQgAAaCw==').buffer,
    );
  });

  test('field type indices cannot escape a recursive group', () {
    for (final explicit in [false, true]) {
      final bytes = Uint8List.fromList([
        0,
        97,
        115,
        109,
        1,
        0,
        0,
        0,
        1,
        explicit ? 10 : 8,
        2,
        if (explicit) ...[0x4e, 1],
        0x5e,
        0x63,
        1,
        0,
        0x60,
        0,
        0,
      ]).buffer;
      expect(
        () => Module.interpreted(bytes, features: {CoreFeature.gc}),
        throwsA(isA<CompileError>()),
      );
    }
  });

  test('exact heap types use unsigned indices behind the proposal gate', () {
    final bytes = Uint8List.fromList([
      0,
      97,
      115,
      109,
      1,
      0,
      0,
      0,
      1,
      0xca,
      1,
      66,
      for (var i = 0; i < 65; i++) ...[0x60, 0, 0],
      0x60,
      1,
      0x63,
      0x62,
      64,
      0,
    ]).buffer;
    Module.interpreted(bytes, features: {CoreFeature.customDescriptors});
  });

  test('constant expressions use Wasm types before linking', () {
    for (final entry in const {
      'data offset ref.null': 'AGFzbQEAAAAFAwEAAQsHAQDQcAsBYQ==',
      'element offset ref.null': 'AGFzbQEAAAAEBAFwAAEJBgEA0HALAA==',
      'externref as funcref global': 'AGFzbQEAAAACBgEAAANvAAYGAXAAIwAL',
      'v128 as i32 global': 'AGFzbQEAAAAGFgF/AP0MAAAAAAAAAAAAAAAAAAAAAAs=',
      'ref.null as i32 struct field': 'AGFzbQEAAAABBQFfAX8ABgkBawDQcPsAAAs=',
    }.entries) {
      expect(
        () => Module.interpreted(base64Decode(entry.value).buffer),
        throwsA(isA<CompileError>()),
        reason: entry.key,
      );
    }
  });

  test('ref.null requires a valid signed 33-bit heap type', () {
    for (final entry in const {
      'unknown ref.null type': 'AGFzbQEAAAABBAFgAAADAgEACgcBBQDQARoL',
      'overflowing s33 heap type':
          'AGFzbQEAAAABBAFgAAADAgEACgsBCQDQgICAgCAaCw==',
    }.entries) {
      expect(
        () => Module.interpreted(base64Decode(entry.value).buffer),
        throwsA(isA<CompileError>()),
        reason: entry.key,
      );
    }
  });

  for (final entry in const {
    'try ... catch_all': 'AGFzbQEAAAABBAFgAAADAgEACgkBBwAGQAAZCws=',
    'try ... delegate': 'AGFzbQEAAAABBAFgAAADAgEACgkBBwAGQAAYAAs=',
    'try ... rethrow': 'AGFzbQEAAAABBAFgAAADAgEACgsBCQAGQAAZCQALCw==',
  }.entries) {
    test('exception handling rejects retired ${entry.key} encoding', () {
      expect(
        () => Module.interpreted(
          base64Decode(entry.value).buffer,
          features: {CoreFeature.exceptionHandling},
        ),
        throwsA(isA<CompileError>()),
      );
    });
  }

  test('indirect calls reject unknown types during validation', () {
    for (final module in [
      'AGFzbQEAAAABBAFgAAADAgEABAQBcAABCgkBBwBBABEBAAs=', // call_indirect
      'AGFzbQEAAAABBAFgAAADAgEABAQBcAABCgkBBwBBABMBAAs=', // return_call_indirect
    ]) {
      expect(
        () => Module.interpreted(base64Decode(module).buffer),
        throwsA(
          isA<CompileError>().having(
            (e) => e.cause,
            'cause',
            isA<FormatException>(),
          ),
        ),
      );
    }
  });

  test(
    '64-bit memory and table exports preserve their address type on reimport',
    () async {
      final bytes = base64Decode(
        'AGFzbQEAAAAEBQFvBQEEBQQBBQEEBwkCAW0CAAF0AQA=',
      );
      final consumer = base64Decode(
        'AGFzbQEAAAACEgIBaAFtAgUBBAFoAXQBbwUBBAcJAgF0AQABbQIA',
      );
      if (!hasDartIoRuntime && !WebAssembly.validate(bytes.buffer)) {
        markTestSkipped(
          'The host WebAssembly engine does not support memory64.',
        );
        return;
      }
      final module = Module(consumer.buffer);
      void roundtrip(Memory memory, Table table) {
        final exports = Instance(module, {
          'h': {
            'm': ImportExportKind.memory(memory),
            't': ImportExportKind.table(table),
          },
        }).exports;
        final m = (exports['m']! as MemoryImportExportValue).ref;
        final t = (exports['t']! as TableImportExportValue).ref;
        expect(m.grow(1), 1);
        expect(memory.buffer.lengthInBytes, 131072);
        expect(t.grow(1, 'next'), 1);
        expect(table.length, 2);
        expect(table.get(1), 'next');
        table.set(1, 'changed');
        expect(t.get(1), 'changed');
      }

      roundtrip(
        Memory(const MemoryDescriptor.i64(initial: 1, maximum: 4)),
        Table<ExternRef, Object?>(
          const TableDescriptor<ExternRef, Object?>.i64(
            TableKind.externref,
            1,
            4,
          ),
        ),
      );
      for (final source in [
        Module(bytes.buffer),
        await WebAssembly.compileStreaming(
          Stream.fromIterable([bytes.sublist(0, 17), bytes.sublist(17)]),
        ),
      ]) {
        final exports = Instance(source).exports;
        roundtrip(
          (exports['m']! as MemoryImportExportValue).ref,
          (exports['t']! as TableImportExportValue).ref,
        );
      }
    },
  );

  test('supported explicit options are immutable and backend specific', () {
    expect(
      Module.supportedFeatures,
      hasDartIoRuntime ? CoreFeature.values.toSet() : isEmpty,
    );
    expect(
      () => Module.supportedFeatures.add(CoreFeature.multiMemory),
      throwsUnsupportedError,
    );
  });

  test('existing default and explicit empty options still execute', () {
    for (final module in [
      Module(simpleAddModuleBytes().buffer),
      Module(simpleAddModuleBytes().buffer, features: {}),
    ]) {
      final add = Instance(module).exports['add']! as FunctionImportExportValue;
      expect(add.ref([20, 22]), 42);
    }
  });

  test('VM default still rejects multiple memories', () {
    expect(
      () => Module(multiMemoryFixture('operations').buffer),
      throwsA(
        isA<CompileError>().having(
          (e) => e.message,
          'message',
          contains('multiple memories are not enabled'),
        ),
      ),
    );
  }, skip: !hasDartIoRuntime);

  for (final feature in CoreFeature.values) {
    test('JS rejects explicit $feature before compilation', () {
      expect(
        () => Module(Uint8List(0).buffer, features: {feature}),
        throwsA(
          isA<CompileError>().having(
            (e) => e.message,
            'message',
            contains(feature.name),
          ),
        ),
      );
    }, skip: hasDartIoRuntime);
  }

  test('memory.copy uses each offset width and the narrower length', () {
    Module compile(String data) => Module.interpreted(
      base64Decode(data).buffer,
      features: {CoreFeature.multiMemory},
    );
    // forward uses memory.copy 1 0 with (i64, i32, i32), back the reverse.
    final exports = Instance(
      compile(
        'AGFzbQEAAAABDQJgA35/fwBgA39+fwADAwIAAQUFAgABBAEHHgQDbTMyAgADbTY0AgEHZm9yd2FyZAAABGJhY2sAAQobAgwAIAAgASAC/AoBAAsMACAAIAEgAvwKAAEL',
      ),
    ).exports;
    Uint8List bytes(String name) =>
        (exports[name]! as MemoryImportExportValue).ref.buffer.asUint8List();
    final forward = (exports['forward']! as FunctionImportExportValue).ref;
    final back = (exports['back']! as FunctionImportExportValue).ref;
    bytes('m32')[1] = 42;
    forward([BigInt.two, 1, 1]);
    expect(bytes('m64')[2], 42);
    back([3, BigInt.two, 1]);
    expect(bytes('m32')[3], 42);
    expect(
      () => back([0, BigInt.one << 32, 1]),
      throwsA(predicate((e) => e.toString().contains('out of bounds'))),
    );
    // A mixed copy cannot consume an i64 length.
    expect(
      () => compile('AGFzbQEAAAABBAFgAAADAgEABQUCAAEEAQoOAQwAQgBBAEIA/AoBAAs='),
      throwsA(isA<CompileError>()),
    );
  });

  test('failed 64-bit growth returns -1 and leaves sizes unchanged', () {
    final module = Module.interpreted(
      base64Decode(
        'AGFzbQEAAAABBwFgAX4Cf38DAgEABAUBcAUAAQUEAQUAAQcIAQRncm93AAAKEQEPACAAQACn0HAgAPwPAKcL',
      ).buffer,
    );
    final grow =
        (Instance(module).exports['grow']! as FunctionImportExportValue).ref;
    expect(grow([BigInt.one << 63]), [-1, -1]);
    expect(grow([BigInt.one]), [0, 0]);
  });

  if (!hasDartIoRuntime) return;

  test(
    'VM defaults and explicit empty options still reject EH instructions',
    () {
      for (final features in <Set<CoreFeature>>[
        {},
        {CoreFeature.multiMemory},
      ]) {
        expect(
          () => Module(hostTagFixture('empty').buffer, features: features),
          throwsA(isA<CompileError>()),
        );
      }
      expect(
        () => Module(hostTagFixture('empty').buffer),
        throwsA(isA<CompileError>()),
      );
    },
  );

  test('VM explicitly enables EH instructions alongside other options', () {
    final options = {CoreFeature.exceptionHandling, CoreFeature.multiMemory};
    final module = Module(hostTagFixture('empty').buffer, features: options);
    options.clear();
    final instance = Instance(module, {
      'host': {
        'tick': ImportExportKind.function((_) => null),
        'tag': ImportExportKind.tag(Tag(const TagDescriptor(parameters: []))),
      },
    });
    expect(
      (instance.exports['catch']! as FunctionImportExportValue).ref([]),
      isNull,
    );
  });

  test('VM tag-only declarations require explicit exception handling', () {
    for (final fixture in ['final_import', 'exported_payloads']) {
      final bytes = hostTagFixture(fixture);
      expect(() => Module(bytes.buffer), throwsA(isA<CompileError>()));
      expect(
        () => Module(bytes.buffer, features: {}),
        throwsA(isA<CompileError>()),
      );
      expect(
        () => Module(bytes.buffer, features: {CoreFeature.exceptionHandling}),
        returnsNormally,
      );
    }
  });

  test('different memory indices may share one imported memory', () {
    final shared = Memory(const MemoryDescriptor(initial: 1, maximum: 2));
    final module = Module(
      multiMemoryFixture('operations').buffer,
      features: {CoreFeature.multiMemory},
    );
    final instance = Instance(module, {
      'host': {
        'tick': ImportExportKind.function((_) => null),
        'left': ImportExportKind.memory(shared),
        'right': ImportExportKind.memory(shared),
      },
    });
    final left = (instance.exports['left']! as MemoryImportExportValue).ref;
    expect(left.buffer.asUint8List().sublist(2, 6), [0x11, 0x22, 0x33, 0x44]);
    (instance.exports['store']! as FunctionImportExportValue).ref([6, 42]);
    expect(left.buffer.asByteData().getUint32(6, Endian.little), 42);
    expect(
      (instance.exports['grow']! as FunctionImportExportValue).ref([1]),
      1,
    );
    expect(left.buffer.lengthInBytes, 131072);
  });

  test('opt-in preserves memory import limit checks', () {
    final module = Module(
      multiMemoryFixture('operations').buffer,
      features: {CoreFeature.multiMemory},
    );
    expect(
      () => Instance(module, {
        'host': {
          'tick': ImportExportKind.function((_) => null),
          'left': ImportExportKind.memory(
            Memory(const MemoryDescriptor(initial: 0, maximum: 2)),
          ),
          'right': ImportExportKind.memory(
            Memory(const MemoryDescriptor(initial: 1, maximum: 3)),
          ),
        },
      }),
      throwsA(isA<LinkError>()),
    );
  });

  for (final asyncHost in [false, true]) {
    test(
      'multi-memory operations and imports, async host=$asyncHost',
      () async {
        final options = {CoreFeature.multiMemory};
        final module = Module(
          multiMemoryFixture('operations').buffer,
          features: options,
        );
        options.clear(); // Compilation owns its feature configuration.
        final left = Memory(const MemoryDescriptor(initial: 1, maximum: 2));
        final right = Memory(const MemoryDescriptor(initial: 1, maximum: 3));
        final tick = asyncHost
            ? (List<Object?> _) async => null
            : (List<Object?> _) => null;
        final imports = <String, Map<String, ImportValue>>{
          'host': {
            'tick': ImportExportKind.function(tick),
            'left': ImportExportKind.memory(left),
            'right': ImportExportKind.memory(right),
          },
        };
        final instance = Instance(module, imports);
        final second = Instance(module, imports);
        Memory memory(String name, [Instance? from]) =>
            ((from ?? instance).exports[name]! as MemoryImportExportValue).ref;
        Future<Object?> call(String name, List<Object?> args) async =>
            (instance.exports[name]! as FunctionImportExportValue).ref(args);

        memory('rightAlias').buffer.asUint8List()[20] = 0x55;
        expect(right.buffer.asUint8List()[20], 0x55);
        expect(memory('right').buffer.asUint8List()[20], 0x55);
        expect(memory('right', second).buffer.asUint8List()[20], 0x55);
        memory('left').buffer.asUint8List()[20] = 0x66;
        expect(left.buffer.asUint8List()[20], 0x66);
        expect(await call('load', [2]), 0x44332211);
        await call('store', [6, 0x12345678]);
        expect(
          right.buffer.asByteData().getUint32(6, Endian.little),
          0x12345678,
        );
        expect(left.buffer.asUint8List().take(10), everyElement(0));
        await call('copy', [0, 2, 8]);
        expect(memory('local').buffer.asUint8List().take(8), [
          0x11,
          0x22,
          0x33,
          0x44,
          0x78,
          0x56,
          0x34,
          0x12,
        ]);
        expect(
          memory('local', second).buffer.asUint8List().take(8),
          everyElement(0),
        );
        await call('fill', [2, 0xfe, 2]);
        expect(right.buffer.asUint8List().sublist(2, 4), [0xfe, 0xfe]);
        await call('init', [10, 0, 2]);
        expect(memory('local').buffer.asUint8List().sublist(10, 12), [
          0xab,
          0xcd,
        ]);
        await call('drop', []);
        await expectLater(
          call('init', [0, 0, 1]),
          throwsA(
            predicate<Object>(
              (e) => e
                  .toString()
                  .toLowerCase()
                  .replaceAll('-', ' ')
                  .contains('out of bounds'),
            ),
          ),
        );
        expect(await call('size', []), 1);
        expect(await call('grow', [1]), 1);
        expect(await call('size', []), 2);
        expect(memory('rightAlias').buffer.lengthInBytes, 131072);
        expect(memory('right', second).buffer.lengthInBytes, 131072);
        expect(left.buffer.lengthInBytes, 65536);
        expect(memory('local').buffer.lengthInBytes, 65536);
        expect(await call('grow', [2]), -1);
        await call('copy', [65536, 131072, 0]);
        await expectLater(
          call('copy', [65537, 0, 0]),
          throwsA(
            predicate<Object>(
              (e) => e
                  .toString()
                  .toLowerCase()
                  .replaceAll('-', ' ')
                  .contains('out of bounds'),
            ),
          ),
        );
        await expectLater(
          call('load', [131071]),
          throwsA(
            predicate<Object>(
              (e) => e
                  .toString()
                  .toLowerCase()
                  .replaceAll('-', ' ')
                  .contains('out of bounds'),
            ),
          ),
        );
      },
    );
  }

  for (final name in [
    'invalid_index',
    'invalid_copy',
    'invalid_alignment',
    'invalid_type',
    'simd_combination',
    'table_combination',
    'gc_combination',
  ]) {
    test('opt-in rejects $name', () {
      expect(
        () => Module(
          multiMemoryFixture(name).buffer,
          features: {CoreFeature.multiMemory},
        ),
        throwsA(isA<CompileError>()),
      );
    });
  }

  test('active segment bounds fail at instantiation', () {
    final module = Module(
      multiMemoryFixture('active_bounds').buffer,
      features: {CoreFeature.multiMemory},
    );
    expect(() => Instance(module), throwsA(isA<LinkError>()));
  });
}
