import 'package:test/test.dart';
import 'package:wasd/wasm.dart';
import 'package:wasd/src/wasm/backend/native/global.dart' as native_global;
import 'package:wasd/src/wasm/backend/native/reference_values.dart'
    show ReferenceValues;

import 'support/host_global_fixtures.dart';
import 'support/runtime_environment.dart';

const List<ValueKind> _kinds = [
  ValueKind.i32,
  ValueKind.i64,
  ValueKind.f32,
  ValueKind.f64,
];

Object _sample(ValueKind kind, int value) => switch (kind) {
  ValueKind.i64 => BigInt.from(value),
  ValueKind.f32 || ValueKind.f64 => value.toDouble(),
  _ => value,
};

Global _global(ValueKind kind, bool mutable, int value) => switch (kind) {
  ValueKind.i32 => Global<Int32, int>(
    GlobalDescriptor<Int32, int>(value: ValueKind.i32, mutable: mutable),
    value,
  ),
  ValueKind.i64 => Global<Int64, BigInt>(
    GlobalDescriptor<Int64, BigInt>(value: ValueKind.i64, mutable: mutable),
    BigInt.from(value),
  ),
  ValueKind.f32 => Global<Float32, double>(
    GlobalDescriptor<Float32, double>(value: ValueKind.f32, mutable: mutable),
    value.toDouble(),
  ),
  ValueKind.f64 => Global<Float64, double>(
    GlobalDescriptor<Float64, double>(value: ValueKind.f64, mutable: mutable),
    value.toDouble(),
  ),
  _ => throw UnsupportedError('Unsupported test kind $kind'),
};

void _expectValue(Object? actual, Object expected) {
  expect(
    expected is BigInt && actual is int ? BigInt.from(actual) : actual,
    expected,
  );
}

void main() {
  for (final kind in _kinds) {
    for (final mutable in [false, true]) {
      for (final asyncHost in [false, true]) {
        test(
          '${kind.name} mutable=$mutable asyncHost=$asyncHost stays bound',
          () async {
            final global = _global(kind, mutable, 21);
            final module = Module(
              hostGlobalFixture(
                '${kind.name}_${mutable ? 'mutable' : 'immutable'}',
              ).buffer,
            );
            final tick = asyncHost
                ? (List<Object?> _) async => null
                : (List<Object?> _) => null;
            final imports = <String, ModuleBindings>{
              'host': {'tick': FuncRef(tick), 'value': global},
            };
            final first = Instance(module, imports);
            final second = Instance(module, imports);
            _expectValue(await _callAsync(first, 'get', []), _sample(kind, 21));
            if (mutable) {
              global.value = _sample(kind, 42);
              _expectValue(
                await _callAsync(first, 'get', []),
                _sample(kind, 42),
              );
              _expectValue(
                await _callAsync(second, 'get', []),
                _sample(kind, 42),
              );
              await _callAsync(first, 'set', [_sample(kind, 63)]);
              _expectValue(global.value, _sample(kind, 63));
              _expectValue(
                await _callAsync(second, 'get', []),
                _sample(kind, 63),
              );
            } else {
              expect(() => global.value = _sample(kind, 42), throwsA(anything));
              _expectValue(
                await _callAsync(second, 'get', []),
                _sample(kind, 21),
              );
            }
          },
        );
      }
    }
    for (final mutable in [false, true]) {
      for (final actualKind in _kinds.where((other) => other != kind)) {
        test(
          '${kind.name} rejects ${actualKind.name} import mutable=$mutable',
          () {
            final module = Module(
              hostGlobalFixture(
                '${kind.name}_${mutable ? 'mutable' : 'immutable'}',
              ).buffer,
            );
            final global = _global(actualKind, mutable, 21);
            expect(
              () => Instance(module, {
                'host': {'tick': FuncRef((_) => null), 'value': global},
              }),
              throwsA(
                isA<LinkError>().having(
                  (e) => e.message,
                  'message',
                  hasDartIoRuntime
                      ? contains('incompatible import type')
                      : contains('imported global does not match'),
                ),
              ),
            );
          },
        );
      }
      test('${kind.name} rejects opposite mutability expected=$mutable', () {
        final module = Module(
          hostGlobalFixture(
            '${kind.name}_${mutable ? 'mutable' : 'immutable'}',
          ).buffer,
        );
        final global = _global(kind, !mutable, 21);
        expect(
          () => Instance(module, {
            'host': {'tick': FuncRef((_) => null), 'value': global},
          }),
          throwsA(
            isA<LinkError>().having(
              (e) => e.message,
              'message',
              hasDartIoRuntime
                  ? contains('incompatible import type')
                  : contains('imported global does not match'),
            ),
          ),
        );
      });
    }
  }

  test('i64 host binding preserves all 64 bits through scalar exports', () {
    final original = BigInt.parse('fedcba9876543210', radix: 16).toSigned(64);
    final value = Global<Int64, BigInt>(
      const GlobalDescriptor<Int64, BigInt>(
        value: ValueKind.i64,
        mutable: true,
      ),
      original,
    );
    final instance = Instance(Module(hostGlobalFixture('i64_mutable').buffer), {
      'host': {'tick': FuncRef((_) => null), 'value': value},
    });
    expect(value.value, original);
    final exported = _exportGlobal(instance);
    expect(exported.value, original);
    expect(_call(instance, 'get'), original);
    expect((instance.exports['getLo'] as FuncRef)([]), 0x76543210);
    expect((instance.exports['getHi'] as FuncRef)([]), -19088744);
    exported.value = BigInt.parse('1234567887654321', radix: 16);
    expect((instance.exports['getLo'] as FuncRef)([]), -2023406815);
    expect((instance.exports['getHi'] as FuncRef)([]), 0x12345678);
  });

  _referenceGlobalTests();

  if (!hasDartIoRuntime) return;

  test('VM binds distinct globals whose old runtime keys collided', () {
    final raw = Global<Int32, int>(
      const GlobalDescriptor<Int32, int>(value: ValueKind.i32),
      0x100000001,
    );
    final instance = Instance(
      Module(hostGlobalFixture('name_collision').buffer),
      {
        'a': {'b::c': raw},
        'a::b': {'c': _global(ValueKind.i32, false, 21)},
      },
    );
    expect((instance.exports['first'] as FuncRef)([]), 1);
    expect((instance.exports['second'] as FuncRef)([]), 21);
    expect(raw.value, 1);
  });

  test('VM global selection preserves module and field name boundaries', () {
    final raw = Global<Int32, int>(
      const GlobalDescriptor<Int32, int>(value: ValueKind.i32),
      0x100000001,
    );
    final module = Module(hostGlobalFixture('name_boundary').buffer);
    expect(
      () => Instance(module, {
        'a::b': {'c': raw},
      }),
      throwsA(isA<LinkError>()),
    );
    expect(raw.value, 0x100000001);
    final declared = _global(ValueKind.i32, false, 21);
    final instance = Instance(module, {
      'a': {'b::c': declared},
      'a::b': {'c': raw},
    });
    expect((instance.exports['get'] as FuncRef)([]), 21);
    expect(raw.value, 0x100000001);
  });

  test('VM unused numeric globals stay standalone in superset imports', () {
    final wide = (BigInt.one << 65) + BigInt.one;
    final fraction = 1.0 + 1.0 / 16777216;
    final values = <String, Global>{
      'i32': Global<Int32, int>(
        const GlobalDescriptor<Int32, int>(value: ValueKind.i32),
        0x100000001,
      ),
      'i64': Global<Int64, BigInt>(
        const GlobalDescriptor<Int64, BigInt>(value: ValueKind.i64),
        wide,
      ),
      'f32': Global<Float32, double>(
        const GlobalDescriptor<Float32, double>(value: ValueKind.f32),
        fraction,
      ),
    };
    Instance(Module(hostGlobalFixture('f32_export_bits').buffer), {
      'unused': {for (final entry in values.entries) entry.key: entry.value},
    });
    expect(values['i32']!.value, 0x100000001);
    expect(values['i64']!.value, wide);
    expect(values['f32']!.value, fraction);
  });

  test('VM unused reference and foreign globals do not prevent linking', () {
    final value = _global(ValueKind.i32, true, 21);
    final instance = Instance(Module(hostGlobalFixture('i32_mutable').buffer), {
      'host': {
        'tick': FuncRef((_) => null),
        'value': value,
        'extra': Global<ExternRef, Object?>(
          const GlobalDescriptor<ExternRef, Object?>(
            value: ValueKind.externref,
          ),
          null,
        ),
      },
      'unused': {'value': _ForeignGlobal()},
    });
    expect((instance.exports['get'] as FuncRef)([]), 21);
  });

  test('VM a global supplied for a function import remains standalone', () {
    final value = Global<Int32, int>(
      const GlobalDescriptor<Int32, int>(value: ValueKind.i32),
      0x100000001,
    );
    expect(
      () => Instance(Module(hostGlobalFixture('i32_mutable').buffer), {
        'host': {'tick': value, 'value': _global(ValueKind.i32, true, 21)},
      }),
      throwsA(isA<LinkError>()),
    );
    expect(value.value, 0x100000001);
  });

  for (final kind in ['f32', 'f64']) {
    for (final asyncHost in [false, true]) {
      test(
        'VM $kind export getter/re-import preserves signaling NaN bits async=$asyncHost',
        () async {
          final first = Instance(
            Module(hostGlobalFixture('${kind}_export_bits').buffer),
          );
          final exported = first.exports['value'] as Global;
          expect((exported.value as double).isNaN, isTrue);
          final tick = asyncHost
              ? (List<Object?> _) async => null
              : (List<Object?> _) => null;
          final second = Instance(
            Module(hostGlobalFixture('${kind}_mutable').buffer),
            {
              'host': {'tick': FuncRef(tick), 'value': exported},
            },
          );
          final bits = await Future<Object?>.sync(
            () => (second.exports['bits'] as FuncRef)([]),
          );
          _expectValue(
            bits,
            kind == 'f32'
                ? 0x7fa12345
                : BigInt.parse('7ff0123456789abc', radix: 16),
          );
          _expectValue(
            (first.exports['bits'] as FuncRef)([]),
            kind == 'f32'
                ? 0x7fa12345
                : BigInt.parse('7ff0123456789abc', radix: 16),
          );
        },
      );
    }
  }

  test(
    'VM preserves standalone boxes and converts numeric values when bound',
    () {
      final raw = 0x100000001;
      final value = Global<Int32, int>(
        const GlobalDescriptor<Int32, int>(value: ValueKind.i32, mutable: true),
        raw,
      );
      expect(value.value, raw);
      final module = Module(hostGlobalFixture('i32_mutable').buffer);
      final instance = Instance(module, {
        'host': {'tick': FuncRef((_) => null), 'value': value},
      });
      expect(value.value, 1);
      value.value = 0x1ffffffff;
      expect(value.value, -1);
      expect((instance.exports['get'] as FuncRef)([]), -1);
    },
  );

  test('VM bound i64 wraps and f32 rounds without changing unbound boxes', () {
    final wide = (BigInt.one << 65) + BigInt.one;
    final integer = Global<Int64, BigInt>(
      const GlobalDescriptor<Int64, BigInt>(value: ValueKind.i64),
      wide,
    );
    final fraction = 1.0 + 1.0 / 16777216;
    final float = Global<Float32, double>(
      const GlobalDescriptor<Float32, double>(value: ValueKind.f32),
      fraction,
    );
    expect(integer.value, wide);
    expect(float.value, fraction);
    for (final entry in <String, Global>{
      'i64': integer,
      'f32': float,
    }.entries) {
      Instance(Module(hostGlobalFixture('${entry.key}_immutable').buffer), {
        'host': {'tick': FuncRef((_) => null), 'value': entry.value},
      });
    }
    expect(integer.value, BigInt.one);
    expect(float.value, 1.0);
  });

  test('VM rejects globals whose descriptor cannot be checked', () {
    final module = Module(hostGlobalFixture('i32_mutable').buffer);
    expect(
      () => Instance(module, {
        'host': {'tick': FuncRef((_) => null), 'value': _ForeignGlobal()},
      }),
      throwsA(
        isA<LinkError>().having(
          (e) => e.message,
          'message',
          contains('native backend'),
        ),
      ),
    );
  });

  for (final asyncHost in [false, true]) {
    test(
      'VM preserves host aliases, exported bindings and owned isolation async=$asyncHost',
      () async {
        final module = Module(hostGlobalFixture('alias').buffer);
        final shared = Global<Int32, int>(
          GlobalDescriptor<Int32, int>(value: ValueKind.i32, mutable: true),
          21,
        );
        final isolated = Global<Int32, int>(
          GlobalDescriptor<Int32, int>(value: ValueKind.i32, mutable: true),
          100,
        );
        final tick = asyncHost
            ? (List<Object?> _) async => null
            : (List<Object?> _) => null;
        Instance instance(Global global) => Instance(module, {
          'host': {'tick': FuncRef(tick), 'first': global, 'second': global},
        });
        final first = instance(shared),
            second = instance(shared),
            third = instance(isolated);
        await _callAsync(first, 'set', [42]);
        expect(shared.value, 42);
        expect(await _callAsync(second, 'get', []), 42);
        expect(await _callAsync(third, 'get', []), 100);
        final reexport = first.exports['second'] as Global;
        reexport.value = 63;
        expect(shared.value, 63);
        expect(await _callAsync(second, 'get', []), 63);
        final fourth = Instance(module, {
          'host': {
            'tick': FuncRef(tick),
            'first': reexport,
            'second': reexport,
          },
        });
        await _callAsync(fourth, 'set', [84]);
        expect(shared.value, 84);
        await _callAsync(first, 'setOwned', [123]);
        expect((first.exports['owned'] as Global).value, 123);
        expect((second.exports['owned'] as Global).value, 9);
      },
    );
  }

  test('VM numeric import cannot satisfy an externref declaration', () {
    final module = Module(hostGlobalFixture('ref_import').buffer);
    final value = Global<Int32, int>(
      GlobalDescriptor<Int32, int>(value: ValueKind.i32),
      0,
    );
    expect(
      () => Instance(module, {
        'host': {'value': value},
      }),
      throwsA(
        isA<LinkError>().having(
          (e) => e.message,
          'message',
          hasDartIoRuntime
              ? contains('incompatible import type')
              : contains('imported global does not match'),
        ),
      ),
    );
  });

  test('VM rejects mismatched global before data or start effects', () {
    final module = Module(hostGlobalFixture('start_effect').buffer);
    final memory = Memory(const MemoryDescriptor(initial: 1));
    var starts = 0;
    final wrong = Global<Float32, double>(
      GlobalDescriptor<Float32, double>(value: ValueKind.f32, mutable: true),
      0.0,
    );
    expect(
      () => Instance(module, {
        'host': {
          'value': wrong,
          'memory': memory,
          'started': FuncRef((_) {
            starts++;
            return null;
          }),
        },
      }),
      throwsA(
        isA<LinkError>().having(
          (e) => e.message,
          'message',
          hasDartIoRuntime
              ? contains('incompatible import type')
              : contains('imported global does not match'),
        ),
      ),
    );
    expect(starts, 0);
    expect(memory.buffer.asUint8List()[0], 0);
  });
}

Object? _call(
  Instance instance,
  String name, [
  List<Object?> args = const [],
]) => (instance.exports[name] as FuncRef)(args);

Future<Object?> _callAsync(
  Instance instance,
  String name, [
  List<Object?> args = const [],
]) => Future<Object?>.sync(() => _call(instance, name, args));

Global _exportGlobal(Instance instance, [String name = 'value']) =>
    instance.exports[name] as Global;

Global<ExternRef, Object?> _externGlobal(
  Object? value, {
  bool mutable = true,
}) => Global<ExternRef, Object?>(
  GlobalDescriptor<ExternRef, Object?>(
    value: ValueKind.externref,
    mutable: mutable,
  ),
  value,
);

Instance _referenceInstance(
  String fixture,
  Global global, {
  bool asyncHost = false,
}) => Instance(Module(hostGlobalFixture(fixture).buffer), {
  'host': {
    'tick': FuncRef(
      asyncHost ? (List<Object?> _) async => null : (List<Object?> _) => null,
    ),
    'value': global,
  },
});

void _referenceGlobalTests() {
  group('reference globals', () {
    test(
      'externref nullable host and guest mutations share exported storage',
      () {
        final value = _externGlobal(null);
        final first = _referenceInstance('externref_mutable', value);
        final second = _referenceInstance('externref_mutable', value);
        final exported = _exportGlobal(first);
        expect(value.value, isNull);
        expect(exported.value, isNull);
        expect(_call(first, 'get'), isNull);
        value.value = 'host';
        expect(_call(first, 'get'), 'host');
        expect(_call(second, 'get'), 'host');
        _call(first, 'set', [42]);
        expect(value.value, 42);
        expect(exported.value, 42);
        expect(_call(second, 'get'), 42);
        exported.value = false;
        expect(value.value, false);
        expect(_call(second, 'get'), false);
        _call(second, 'clear');
        expect(value.value, isNull);
        expect(exported.value, isNull);
      },
    );

    test('externref immutable imports and exports reject host mutation', () {
      final value = _externGlobal('constant', mutable: false);
      final instance = _referenceInstance('externref_immutable', value);
      final exported = _exportGlobal(instance);
      expect(_call(instance, 'get'), 'constant');
      expect(exported.value, 'constant');
      expect(() => value.value = null, throwsA(anything));
      expect(() => exported.value = null, throwsA(anything));
      expect(_call(instance, 'get'), 'constant');
      expect(exported.value, 'constant');
    });

    test(
      'externref incompatible imports fail before data and start effects',
      () {
        for (final wrong in <Global>[
          _externGlobal(null, mutable: false),
          _global(ValueKind.i32, true, 21),
        ]) {
          final memory = Memory(const MemoryDescriptor(initial: 1));
          var starts = 0;
          expect(
            () => Instance(
              Module(hostGlobalFixture('externref_start_effect').buffer),
              {
                'host': {
                  'value': wrong,
                  'memory': memory,
                  'started': FuncRef((_) {
                    starts++;
                    return null;
                  }),
                },
              },
            ),
            throwsA(isA<LinkError>()),
          );
          expect(starts, 0);
          expect(memory.buffer.asUint8List()[0], 0);
        }
      },
    );

    test('externref reexported globals keep their shared backing', () {
      final value = _externGlobal('source');
      final first = _referenceInstance('externref_mutable', value);
      final exported = _exportGlobal(first);
      final second = _referenceInstance('externref_mutable', exported);
      _call(second, 'set', ['consumer']);
      expect(value.value, 'consumer');
      expect(exported.value, 'consumer');
      expect(_call(first, 'get'), 'consumer');
      exported.value = null;
      expect(_call(second, 'get'), isNull);
    });

    for (final asyncHost in [false, true]) {
      test(
        'externref preserves arbitrary object identity async=$asyncHost',
        () async {
          final original = Object(), replacement = Object();
          final value = _externGlobal(original);
          final instance = _referenceInstance(
            'externref_mutable',
            value,
            asyncHost: asyncHost,
          );
          final exported = _exportGlobal(instance);
          expect(await _callAsync(instance, 'get'), same(original));
          expect(exported.value, same(original));
          await _callAsync(instance, 'set', [replacement]);
          expect(value.value, same(replacement));
          expect(exported.value, same(replacement));
          value.value = original;
          expect(await _callAsync(instance, 'get'), same(original));
          final values = <Object>[
            <Object>[],
            <String, Object>{},
            (List<Object?> _) => null,
            BigInt.parse('123456789012345678901234567890'),
            (value: Object()),
            _EqualExternal(),
            _EqualExternal(),
            -1,
            0,
            0x10000000,
            0x20000000,
            0x30000000,
            0x40000000,
            (1 << 29) + 3,
            if (!identical(1, 1.0)) (1 << 60) + 1,
          ];
          for (final payload in values) {
            await _callAsync(instance, 'set', [payload]);
            final expected = payload is BigInt || payload is Record
                ? equals(payload)
                : same(payload);
            expect(value.value, expected);
            expect(await _callAsync(instance, 'get'), expected);
          }
          await _callAsync(instance, 'clear');
          expect(value.value, isNull);
          expect(exported.value, isNull);
        },
      );

      test(
        'externref aliases and reexports share storage without owned leakage async=$asyncHost',
        () async {
          final original = Object(), replacement = Object(), owned = Object();
          final shared = _externGlobal(original),
              isolated = _externGlobal(Object());
          final module = Module(hostGlobalFixture('externref_alias').buffer);
          final tick = asyncHost
              ? (List<Object?> _) async => null
              : (List<Object?> _) => null;
          Instance instance(Global global) => Instance(module, {
            'host': {'tick': FuncRef(tick), 'first': global, 'second': global},
          });
          final first = instance(shared),
              second = instance(shared),
              third = instance(isolated);
          await _callAsync(first, 'set', [replacement]);
          expect(shared.value, same(replacement));
          expect(await _callAsync(second, 'get'), same(replacement));
          expect(await _callAsync(third, 'get'), same(isolated.value));
          final reexport = first.exports['second'] as Global;
          final fourth = Instance(module, {
            'host': {
              'tick': FuncRef(tick),
              'first': reexport,
              'second': reexport,
            },
          });
          reexport.value = original;
          expect(await _callAsync(fourth, 'get'), same(original));
          await _callAsync(fourth, 'set', [replacement]);
          expect(shared.value, same(replacement));
          expect(_exportGlobal(first, 'first').value, same(replacement));
          await _callAsync(first, 'setOwned', [owned]);
          expect(_exportGlobal(first, 'owned').value, same(owned));
          expect(_exportGlobal(second, 'owned').value, isNull);
          expect(_exportGlobal(third, 'owned').value, isNull);
          expect(_exportGlobal(fourth, 'owned').value, isNull);
        },
      );
    }

    test('guest-owned externref exports can be mutated and reimported', () {
      final first = Instance(
        Module(hostGlobalFixture('externref_owned').buffer),
      );
      final second = Instance(
        Module(hostGlobalFixture('externref_owned').buffer),
      );
      final exported = _exportGlobal(first),
          original = Object(),
          replacement = Object();
      expect(exported.value, isNull);
      exported.value = original;
      expect(_call(first, 'get'), same(original));
      final consumer = _referenceInstance('externref_mutable', exported);
      _call(consumer, 'set', [replacement]);
      expect(exported.value, same(replacement));
      expect(_call(first, 'get'), same(replacement));
      expect(_exportGlobal(second).value, isNull);
    });

    for (final asyncHost in [false, true]) {
      test(
        'nullable funcref uses genuine cross-instance guest functions async=$asyncHost',
        () async {
          final source = Instance(
            Module(hostGlobalFixture('funcref_owned').buffer),
          );
          final increment = (source.exports['increment'] as FuncRef).ref;
          final value = Global<FuncRef, Function?>(
            const GlobalDescriptor<FuncRef, Function?>(
              value: ValueKind.funcref,
              mutable: true,
            ),
            null,
          );
          final first = _referenceInstance(
            'funcref_mutable',
            value,
            asyncHost: asyncHost,
          );
          final second = _referenceInstance(
            'funcref_mutable',
            value,
            asyncHost: asyncHost,
          );
          final exported = _exportGlobal(first);
          expect(value.value, isNull);
          expect(await _callAsync(first, 'get'), isNull);
          value.value = increment;
          expect(await _callAsync(first, 'get'), same(increment));
          expect(exported.value, same(increment));
          expect(await _callAsync(first, 'call', [41]), 42);
          expect(await _callAsync(second, 'call', [9]), 10);
          expect(_call(source, 'calls'), 2);
          await _callAsync(first, 'clear');
          expect(value.value, isNull);
          expect(exported.value, isNull);
          await _callAsync(second, 'set', [increment]);
          expect(value.value, same(increment));
          expect(await _callAsync(first, 'call', [1]), 2);
          value.value = null;
          expect(await _callAsync(second, 'get'), isNull);
          expect(exported.value, isNull);
        },
      );
    }

    test(
      'an externref list crosses a host callback as a single value',
      () async {
        final marker = <Object?>[Object(), null];
        final module = Module(
          hostGlobalFixture('reference_equivalent_externref').buffer,
        );
        final guest = Instance(module, {
          'host': {'echo': FuncRef((args) => args.single)},
        });
        expect(await _callAsync(guest, 'run', [marker]), same(marker));
      },
    );

    test(
      'a guest export must satisfy every import before data or start effects',
      () {
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final provider = Instance(
          Module(hostGlobalFixture('funcref_owned').buffer),
        );
        var starts = 0;
        expect(
          () => Instance(
            Module(hostGlobalFixture('reference_duplicate_imports').buffer),
            {
              'host': {
                'f': provider.exports['increment'] as FuncRef,
                'memory': memory,
                'started': FuncRef((_) {
                  starts++;
                  return null;
                }),
              },
            },
          ),
          throwsA(isA<LinkError>()),
        );
        expect(starts, 0);
        expect(memory.buffer.asUint8List()[0], 0);
      },
    );

    if (!hasDartIoRuntime) return;

    for (final kind in ['extern', 'func']) {
      for (final sourceEncoding in ['short', 'explicit']) {
        for (final operation in ['ref', 'indirect']) {
          test(
            'VM foreign nullable $kind $sourceEncoding call_$operation',
            () async {
              final provider = Instance(
                Module(hostGlobalFixture('reference_nullable_provider').buffer),
              );
              final consumer = Instance(
                Module(hostGlobalFixture('reference_nullable_foreign').buffer),
                {
                  'provider': {
                    for (final name in [
                      'extern_short',
                      'extern_explicit',
                      'func_short',
                      'func_explicit',
                    ])
                      name: provider.exports[name] as FuncRef,
                  },
                },
              );
              final payload = kind == 'extern'
                  ? Object()
                  : (provider.exports['func_short'] as FuncRef).ref;
              final name = '${kind}_${sourceEncoding}_$operation';
              expect(
                await _callAsync(consumer, name, [payload]),
                same(payload),
              );
              final function = (consumer.exports[name] as FuncRef).ref;
              final reference = ReferenceValues.functionReference(function)!;
              for (final value in [payload, null]) {
                final box =
                    (kind == 'extern'
                            ? _externGlobal(value)
                            : Global<FuncRef, Function?>(
                                const GlobalDescriptor<FuncRef, Function?>(
                                  value: ValueKind.funcref,
                                ),
                                value as Function?,
                              ))
                        as native_global.Global;
                // Exercise the synchronous VM path using a genuine function
                // reference and a carrier produced by the public Global API.
                final results = reference.vm.invokeFunction(
                  reference.functionIndex,
                  [box.host.value],
                );
                expect(results, hasLength(1));
                expect(
                  ReferenceValues.decode(
                    kind == 'extern' ? '6f' : '70',
                    results.single.toExternal(),
                  ),
                  same(value),
                );
              }
            },
          );
        }
      }
    }

    test(
      'VM mutable funcref globals await foreign async guest functions',
      () async {
        final synchronous = Instance(
          Module(hostGlobalFixture('funcref_owned').buffer),
        );
        final syncIncrement = (synchronous.exports['increment'] as FuncRef).ref;
        final events = <String>[];
        final asynchronous = Instance(
          Module(hostGlobalFixture('reference_host_callbacks').buffer),
          {
            'host': {
              'tick': FuncRef((List<Object?> _) async {
                events.add('entered');
                await Future<void>.value();
                events.add('settled');
                return null;
              }),
              'echo': FuncRef((args) => args.single),
              'fail': FuncRef((_) => null),
            },
          },
        );
        final asyncIncrement =
            (asynchronous.exports['increment'] as FuncRef).ref;
        final value = Global<FuncRef, Function?>(
          const GlobalDescriptor<FuncRef, Function?>(
            value: ValueKind.funcref,
            mutable: true,
          ),
          syncIncrement,
        );
        final consumer = _referenceInstance('funcref_mutable', value);
        expect(await _callAsync(consumer, 'get'), same(syncIncrement));
        expect(await _callAsync(consumer, 'call', [9]), 10);
        expect(_call(synchronous, 'calls'), 1);
        expect(await _callAsync(asynchronous, 'calls'), 0);
        value.value = asyncIncrement;
        expect(value.value, same(asyncIncrement));
        expect(await _callAsync(consumer, 'get'), same(asyncIncrement));
        expect(await _callAsync(consumer, 'call', [20]), 21);
        expect(events, ['entered', 'settled']);
        expect(await _callAsync(asynchronous, 'calls'), 1);
        value.value = syncIncrement;
        expect(await _callAsync(consumer, 'get'), same(syncIncrement));
        expect(await _callAsync(consumer, 'call', [30]), 31);
        expect(_call(synchronous, 'calls'), 2);
        expect(await _callAsync(asynchronous, 'calls'), 1);
        expect(events, ['entered', 'settled']);
      },
    );

    for (final route in ['global', 'import']) {
      test(
        'VM awaits a funcref replaced by a synchronous host callback during a call route=$route',
        () async {
          var settled = 0;
          final synchronous = Instance(
            Module(hostGlobalFixture('funcref_owned').buffer),
          );
          final asynchronous = Instance(
            Module(hostGlobalFixture('reference_host_callbacks').buffer),
            {
              'host': {
                'tick': FuncRef((List<Object?> _) async {
                  await Future<void>.delayed(Duration.zero);
                  settled++;
                  return null;
                }),
                'echo': FuncRef((args) => args.single),
                'fail': FuncRef((_) => null),
              },
            },
          );
          final function = (asynchronous.exports['increment'] as FuncRef).ref;
          final value = Global<FuncRef, Function?>(
            const GlobalDescriptor<FuncRef, Function?>(
              value: ValueKind.funcref,
              mutable: true,
            ),
            (synchronous.exports['increment'] as FuncRef).ref,
          );
          Object? tick(List<Object?> _) {
            value.value = function;
            return null;
          }

          final relay = Instance(
            Module(hostGlobalFixture('reference_relay').buffer),
            {
              'host': {'value': value},
            },
          );
          final consumer = route == 'global'
              ? Instance(Module(hostGlobalFixture('funcref_mutable').buffer), {
                  'host': {'value': value, 'tick': FuncRef(tick)},
                })
              : Instance(
                  Module(hostGlobalFixture('reference_import_mutation').buffer),
                  {
                    'host': {
                      'relay': relay.exports['call'] as FuncRef,
                      'tick': FuncRef(tick),
                    },
                  },
                );
          expect(await _callAsync(consumer, 'call', [41]), 42);
          expect(settled, 1);
          expect(value.value, same(function));
          expect(_call(synchronous, 'calls'), 0);
        },
      );
    }

    for (final duringStart in [false, true]) {
      test(
        'VM async funcref remains callable after table copy and global clear start=$duringStart',
        () async {
          var ticks = 0;
          final source = Instance(
            Module(hostGlobalFixture('reference_host_callbacks').buffer),
            {
              'host': {
                'tick': FuncRef((List<Object?> _) async {
                  await Future<void>.delayed(Duration.zero);
                  ticks++;
                  return null;
                }),
                'echo': FuncRef((args) => args.single),
                'fail': FuncRef((_) => null),
              },
            },
          );
          final value = Global<FuncRef, Function?>(
            const GlobalDescriptor<FuncRef, Function?>(
              value: ValueKind.funcref,
              mutable: true,
            ),
            (source.exports['increment'] as FuncRef).ref,
          );
          final consumer = Instance(
            Module(
              hostGlobalFixture(
                duringStart
                    ? 'reference_table_async_start'
                    : 'reference_table_async',
              ).buffer,
            ),
            {
              'host': {'value': value},
            },
          );
          if (!duringStart) await _callAsync(consumer, 'stash');
          expect(value.value, isNull);
          expect(ticks, 0);
          expect(await _callAsync(consumer, 'call', [41]), 42);
          expect(ticks, 1);
          expect(value.value, isNull);
          expect(await _callAsync(source, 'calls'), 1);
        },
      );
    }

    for (final privateStash in [false, true]) {
      for (final ownAsync in [false, true]) {
        test(
          'VM funcref parameters survive table storage private=$privateStash ownAsync=$ownAsync',
          () async {
            var ticks = 0;
            final source = Instance(
              Module(hostGlobalFixture('reference_host_callbacks').buffer),
              {
                'host': {
                  'tick': FuncRef((List<Object?> _) async {
                    await Future<void>.delayed(Duration.zero);
                    ticks++;
                    return null;
                  }),
                  'echo': FuncRef((args) => args.single),
                  'fail': FuncRef((_) => null),
                },
              },
            );
            final function = (source.exports['increment'] as FuncRef).ref;
            final consumer = Instance(
              Module(
                hostGlobalFixture(
                  ownAsync
                      ? 'reference_parameter_own_async'
                      : 'reference_parameter_async',
                ).buffer,
              ),
              {
                if (ownAsync)
                  'host': {'tick': FuncRef((List<Object?> _) async => null)},
              },
            );
            if (privateStash) {
              final stash =
                  (consumer.exports['reference'] as Global).value
                      as WasmFunction;
              await Future<Object?>.sync(() => stash([function]));
            } else {
              await _callAsync(consumer, 'stash', [function]);
            }
            expect(ticks, 0);
            expect(await _callAsync(consumer, 'call', [41]), 42);
            expect(ticks, 1);
          },
        );
      }
    }

    for (final route in ['getter', 'host result']) {
      test(
        'VM async function ingress remains awaitable through $route',
        () async {
          var ticks = 0;
          final source = Instance(
            Module(hostGlobalFixture('reference_host_callbacks').buffer),
            {
              'host': {
                'tick': FuncRef((List<Object?> _) async {
                  await Future<void>.delayed(Duration.zero);
                  ticks++;
                  return null;
                }),
                'echo': FuncRef((args) => args.single),
                'fail': FuncRef((_) => null),
              },
            },
          );
          final function = (source.exports['increment'] as FuncRef).ref;
          final consumer = Instance(
            Module(
              hostGlobalFixture(
                route == 'getter'
                    ? 'reference_parameter_getter'
                    : 'reference_host_function_result',
              ).buffer,
            ),
            {
              if (route == 'host result')
                'host': {'provide': FuncRef((_) => function)},
            },
          );
          if (route == 'getter') {
            final stash = _call(consumer, 'reference') as WasmFunction;
            await Future<Object?>.sync(() => stash([function]));
          } else {
            await _callAsync(consumer, 'stash');
          }
          expect(ticks, 0);
          expect(await _callAsync(consumer, 'call', [41]), 42);
          expect(ticks, 1);
          if (route == 'host result') {
            expect(await _callAsync(consumer, 'direct', [41]), 42);
            expect(ticks, 2);
            final hidden =
                (consumer.exports['reference'] as Global).value as WasmFunction;
            expect(await Future<Object?>.sync(() => hidden([41])), 42);
            expect(ticks, 3);
          }
        },
      );
    }

    for (final route in ['parameter', 'start', 'function import']) {
      test(
        'VM stored functions observe a source becoming asynchronous route=$route',
        () async {
          var ticks = 0;
          final synchronous = Instance(
            Module(hostGlobalFixture('funcref_owned').buffer),
          );
          final asynchronous = Instance(
            Module(hostGlobalFixture('reference_host_callbacks').buffer),
            {
              'host': {
                'tick': FuncRef((List<Object?> _) async {
                  await Future<void>.delayed(Duration.zero);
                  ticks++;
                  return null;
                }),
                'echo': FuncRef((args) => args.single),
                'fail': FuncRef((_) => null),
              },
            },
          );
          final value = Global<FuncRef, Function?>(
            const GlobalDescriptor<FuncRef, Function?>(
              value: ValueKind.funcref,
              mutable: true,
            ),
            (synchronous.exports['increment'] as FuncRef).ref,
          );
          final relay = Instance(
            Module(hostGlobalFixture('reference_relay').buffer),
            {
              'host': {'value': value},
            },
          );
          final relayFunction = (relay.exports['call'] as FuncRef).ref;
          final copied = Global<FuncRef, Function?>(
            const GlobalDescriptor<FuncRef, Function?>(
              value: ValueKind.funcref,
              mutable: true,
            ),
            relayFunction,
          );
          final consumer = route == 'start'
              ? Instance(
                  Module(
                    hostGlobalFixture('reference_table_async_start').buffer,
                  ),
                  {
                    'host': {'value': copied},
                  },
                )
              : route == 'function import'
              ? Instance(
                  Module(hostGlobalFixture('reference_import_call').buffer),
                  {
                    'host': {'relay': FuncRef(relayFunction)},
                  },
                )
              : Instance(
                  Module(hostGlobalFixture('reference_parameter_async').buffer),
                );
          if (route == 'start') {
            expect(copied.value, isNull);
          } else if (route == 'parameter') {
            expect(
              _call(consumer, 'stash', [relayFunction]),
              isNot(isA<Future>()),
            );
          }
          expect(_call(consumer, 'call', [41]), 42);
          value.value = (asynchronous.exports['increment'] as FuncRef).ref;
          expect(await _callAsync(consumer, 'call', [41]), 42);
          expect(ticks, 1);
        },
      );
    }

    test(
      'VM imported guest ref.func globals preserve the originating function',
      () async {
        final source = Instance(
          Module(hostGlobalFixture('funcref_owned').buffer),
        );
        final function = (source.exports['increment'] as FuncRef).ref;
        final module = Module(
          hostGlobalFixture('reference_import_alias').buffer,
        );
        final alias = Instance(module, {
          'host': {'f': FuncRef(function)},
        });
        final global = alias.exports['reference'] as Global;
        expect(global.value, same(function));
        expect((alias.exports['direct'] as FuncRef).ref, same(function));
        expect(await _callAsync(alias, 'get'), same(function));
        final rebound = Instance(module, {
          'host': {'f': FuncRef(global.value as WasmFunction)},
        });
        expect((rebound.exports['reference'] as Global).value, same(function));
        expect(await _callAsync(rebound, 'call', [41]), 42);
      },
    );

    test('VM imported guest function types reject before start', () {
      final source = Instance(
        Module(hostGlobalFixture('funcref_owned').buffer),
      );
      final function = (source.exports['increment'] as FuncRef).ref;
      var starts = 0;
      expect(
        () => Instance(
          Module(hostGlobalFixture('reference_import_signature').buffer),
          {
            'host': {
              'f': FuncRef(function),
              'started': FuncRef((_) {
                starts++;
                return null;
              }),
            },
          },
        ),
        throwsA(isA<LinkError>()),
      );
      expect(starts, 0);
    });

    test(
      'VM synchronous guest function imports remain callable from start',
      () {
        final source = Instance(
          Module(hostGlobalFixture('funcref_owned').buffer),
        );
        final function = (source.exports['increment'] as FuncRef).ref;
        final instance = Instance(
          Module(hostGlobalFixture('reference_import_start').buffer),
          {
            'host': {'relay': FuncRef(function)},
          },
        );
        expect(_call(source, 'calls'), 1);
        expect(_call(instance, 'call', [41]), 42);
        expect(_call(source, 'calls'), 2);
      },
    );

    test('VM private function returns a non-nullable function reference', () {
      final instance = Instance(
        Module(hostGlobalFixture('reference_hidden_signature').buffer),
      );
      final hidden =
          (instance.exports['reference'] as Global).value as WasmFunction;
      expect((hidden([]) as WasmFunction)([]), isNull);
      expect((instance.exports['calls'] as Global).value, 1);
    });

    test(
      'VM reference host callbacks preserve externref argument and result identity',
      () {
        final input = Object(), replacement = Object();
        Object? seen, result = replacement;
        final instance = Instance(
          Module(hostGlobalFixture('reference_host_callbacks').buffer),
          {
            'host': {
              'tick': FuncRef((_) => null),
              'echo': FuncRef((args) {
                expect(args, hasLength(1));
                seen = args.single;
                return result;
              }),
              'fail': FuncRef((_) => null),
            },
          },
        );
        expect(_call(instance, 'roundtrip', [input]), same(replacement));
        expect(seen, same(input));
        result = null;
        expect(_call(instance, 'roundtrip', [null]), isNull);
        expect(seen, isNull);
      },
    );

    test('VM reference host callbacks preserve the original host error', () {
      final failure = StateError('host callback sentinel');
      Object? fail(List<Object?> _) => throw failure;
      final instance = Instance(
        Module(hostGlobalFixture('reference_host_callbacks').buffer),
        {
          'host': {
            'tick': FuncRef((_) => null),
            'echo': FuncRef((args) => args.single),
            'fail': FuncRef(fail),
          },
        },
      );
      expect(() => _call(instance, 'fail'), throwsA(same(failure)));
    });
    test(
      'VM guest funcref globals reexport identity and enforce indirect signatures',
      () {
        final source = Instance(
          Module(hostGlobalFixture('funcref_owned').buffer),
        );
        final increment = (source.exports['increment'] as FuncRef).ref;
        final wrong = (source.exports['wrong'] as FuncRef).ref;
        final exported = _exportGlobal(source);
        expect(exported.value, same(increment));
        expect(_call(source, 'get'), same(increment));
        expect((exported.value as WasmFunction)([9]), 10);
        final first = _referenceInstance('reference_relay', exported);
        final second = _referenceInstance(
          'reference_relay',
          _exportGlobal(first),
        );
        expect(_call(first, 'call', [21]), 22);
        expect(_call(second, 'call', [31]), 32);
        _call(source, 'setWrong');
        expect(exported.value, same(wrong));
        final calls = _call(source, 'calls');
        expect(
          () => _call(first, 'call', [1]),
          throwsA(
            isA<Object>().having(
              (error) => error.toString(),
              'trap',
              contains('call_indirect signature mismatch trap'),
            ),
          ),
        );
        expect(_call(source, 'calls'), calls);
        exported.value = increment;
        expect(_call(second, 'call', [41]), 42);
        _call(first, 'clear');
        expect(exported.value, isNull);
        expect(_call(source, 'get'), isNull);
        expect(
          () => _call(second, 'call', [1]),
          throwsA(
            isA<Object>().having(
              (error) => error.toString(),
              'trap',
              contains('call_indirect to null table element'),
            ),
          ),
        );
      },
    );

    test('VM immutable funcref imports and exports reject mutation', () {
      final source = Instance(
        Module(hostGlobalFixture('funcref_owned').buffer),
      );
      final increment = (source.exports['increment'] as FuncRef).ref;
      final value = Global<FuncRef, Function?>(
        const GlobalDescriptor<FuncRef, Function?>(value: ValueKind.funcref),
        increment,
      );
      final instance = _referenceInstance('funcref_immutable', value);
      expect(_call(instance, 'get'), same(increment));
      expect(_call(instance, 'call', [5]), 6);
      expect(() => value.value = null, throwsStateError);
      expect(() => _exportGlobal(instance).value = null, throwsStateError);
      final immutable = _exportGlobal(source, 'immutable');
      expect(() => immutable.value = null, throwsStateError);
      final reimport = _referenceInstance('funcref_immutable', immutable);
      expect(_call(reimport, 'call', [8]), 9);
      expect(immutable.value, same(increment));
    });

    test('VM ordinary Dart closures cannot forge guest funcref provenance', () {
      final source = Instance(
        Module(hostGlobalFixture('funcref_owned').buffer),
      );
      final increment = (source.exports['increment'] as FuncRef).ref;
      Object? fake(List<Object?> args) => args.length;
      final standalone = Global<FuncRef, Function?>(
        const GlobalDescriptor<FuncRef, Function?>(
          value: ValueKind.funcref,
          mutable: true,
        ),
        fake,
      );
      expect(
        () => _referenceInstance('reference_relay', standalone),
        throwsA(isA<LinkError>()),
      );
      expect(standalone.value, same(fake));
      final value = Global<FuncRef, Function?>(
        const GlobalDescriptor<FuncRef, Function?>(
          value: ValueKind.funcref,
          mutable: true,
        ),
        increment,
      );
      final instance = _referenceInstance('reference_relay', value);
      expect(
        () => value.value = fake,
        throwsA(
          anyOf(
            isA<ArgumentError>(),
            isA<UnsupportedError>(),
            isA<StateError>(),
          ),
        ),
      );
      expect(value.value, same(increment));
      expect(_call(instance, 'call', [10]), 11);
      final exported = _exportGlobal(source);
      expect(
        () => exported.value = fake,
        throwsA(
          anyOf(
            isA<ArgumentError>(),
            isA<UnsupportedError>(),
            isA<StateError>(),
          ),
        ),
      );
      expect(exported.value, same(increment));
    });

    test(
      'VM funcref mismatches and untrusted closures fail before instantiation effects',
      () {
        final source = Instance(
          Module(hostGlobalFixture('funcref_owned').buffer),
        );
        final increment = (source.exports['increment'] as FuncRef).ref;
        for (final wrong in <Global>[
          _externGlobal(null),
          _global(ValueKind.i32, true, 0),
          Global<FuncRef, Function?>(
            const GlobalDescriptor<FuncRef, Function?>(
              value: ValueKind.funcref,
            ),
            increment,
          ),
          Global<FuncRef, Function?>(
            const GlobalDescriptor<FuncRef, Function?>(
              value: ValueKind.funcref,
              mutable: true,
            ),
            (List<Object?> args) => args.length,
          ),
        ]) {
          final memory = Memory(const MemoryDescriptor(initial: 1));
          var starts = 0;
          expect(
            () => Instance(
              Module(hostGlobalFixture('funcref_start_effect').buffer),
              {
                'host': {
                  'value': wrong,
                  'memory': memory,
                  'started': FuncRef((_) {
                    starts++;
                    return null;
                  }),
                },
              },
            ),
            throwsA(isA<LinkError>()),
          );
          expect(starts, 0);
          expect(memory.buffer.asUint8List()[0], 0);
        }
      },
    );

    for (final kind in ['externref', 'funcref']) {
      for (final guestImport in [false, true]) {
        test(
          'VM duplicate $kind imports accept equivalent nullable encodings guest=$guestImport',
          () async {
            final instance = Instance(
              Module(hostGlobalFixture('reference_equivalent_$kind').buffer),
              {
                'host': {'echo': FuncRef((args) => args.single)},
              },
            );
            final consumer = guestImport
                ? Instance(
                    Module(
                      hostGlobalFixture('reference_equivalent_$kind').buffer,
                    ),
                    {
                      'host': {'echo': instance.exports['run'] as FuncRef},
                    },
                  )
                : instance;
            final source = Instance(
              Module(hostGlobalFixture('funcref_owned').buffer),
            );
            final Object value = kind == 'externref'
                ? Object()
                : (source.exports['increment'] as FuncRef).ref;
            expect(await _callAsync(consumer, 'run', [value]), same(value));
            expect(await _callAsync(consumer, 'run', [null]), isNull);
          },
        );
      }
    }

    test('VM non-nullable externref accepts objects and rejects null', () {
      final instance = Instance(
        Module(hostGlobalFixture('reference_unsupported_function').buffer),
      );
      expect(_call(instance, 'answer'), 42);
      final ref = Object();
      expect(_call(instance, 'unused', [ref]), same(ref));
      expect(() => _call(instance, 'unused', [null]), throwsArgumentError);
    });

    test(
      'VM non-nullable typed global enforces the declared function type',
      () {
        final memory = Memory(const MemoryDescriptor(initial: 1));
        var starts = 0;
        final instance = Instance(
          Module(hostGlobalFixture('funcref_nonnullable_effect').buffer),
          {
            'host': {
              'memory': memory,
              'started': FuncRef((_) {
                starts++;
                return null;
              }),
            },
          },
        );
        final global = instance.exports['value'] as Global;
        expect(() => global.value = null, throwsArgumentError);
        expect((global.value as WasmFunction)([41]), 42);
        expect(starts, 1);
        expect(memory.buffer.asUint8List()[0], 0x78);
      },
    );
  });
}

class _ForeignGlobal implements Global<Int32, int> {
  @override
  int value = 0;
}

class _EqualExternal {
  @override
  bool operator ==(Object other) => other is _EqualExternal;

  @override
  int get hashCode => 0;
}
