import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/wasm.dart' as wasm;

import 'support/core_multi_memory_fixtures.dart';
import 'support/host_tag_fixtures.dart';

wasm.Module _module(String data) =>
    wasm.Module.interpreted(base64Decode(data).buffer);

wasm.WasmFunction _function(wasm.Instance instance, String name) =>
    (instance.exports[name]! as wasm.FunctionImportExportValue).ref;

void main() {
  test('host functions follow declared supertypes across recursive groups', () {
    // The imported function and an unrelated subtype share a signature and
    // depth. Only its own parent accepts both the reference and indirect call.
    final module = wasm.Module.interpreted(
      base64Decode(
        'AGFzbQEAAAABJAVOAlAAYAABf18AUABgAAF/TwEAYAABf08BAmAAAX9gAAJ/fwIHAQFtAWYAAwMEAwUCAgQEAXAAAQcZAwR0ZXN0AAEGcGFyZW50AAIFd3JvbmcAAwkHAQBBAAsBAAoeAwwA0gD7FADSAPsUBAsHAEEAEQAACwcAQQARBAALACEEbmFtZQEEAQABZgQUBAABYQIBYgMEbGVmdAQFcmlnaHQ=',
      ).buffer,
      features: {wasm.CoreFeature.gc},
    );
    final instance = wasm.Instance(module, {
      'm': {'f': wasm.ImportExportKind.function((_) => 42)},
    });
    expect(_function(instance, 'test')([]), [1, 0]);
    expect(_function(instance, 'parent')([]), 42);
    expect(
      () => _function(instance, 'wrong')([]),
      throwsA(predicate((e) => '$e'.contains('signature mismatch'))),
    );
  });

  test('portable modules keep their interpreter and opt-in features', () async {
    for (final (fixture, feature) in [
      ('simd_combination', wasm.CoreFeature.simd),
      ('gc_combination', wasm.CoreFeature.gc),
      ('table_combination', wasm.CoreFeature.multiTable),
    ]) {
      final module = wasm.Module.interpreted(
        multiMemoryFixture(fixture).buffer,
        features: {wasm.CoreFeature.multiMemory, feature},
      );
      expect(wasm.Module.imports(module), isEmpty);
      expect(wasm.Module.exports(module), isEmpty);
      expect(wasm.Instance(module).exports, isEmpty);
      expect(
        (await wasm.WebAssembly.instantiateModule(module)).exports,
        isEmpty,
      );
    }
    final tagged = wasm.Module.interpreted(
      hostTagFixture('empty').buffer,
      features: {wasm.CoreFeature.exceptionHandling},
    );
    expect(wasm.Module.exports(tagged), isNotEmpty);
  });

  test(
    'portable v128 crosses functions, mutable globals and exception tags',
    () async {
      // echo(param) -> out, returning (imported vector, out); raise throws out.
      final module = wasm.Module.interpreted(
        base64Decode(
          'AGFzbQEAAAABEwRgAXsAYAF7AXtgAXsCe3tgAAACHwMBaAZ2ZWN0b3IDewEBaAN0YWcEAAABaARlY2hvAAEDAwICAwYWAXsB/QwAAAAAAAAAAAAAAAAAAAAACwchBAN0YWcEAANvdXQDAQlyb3VuZHRyaXAAAQVyYWlzZQACChUCDAAjACAAEAAkASMBCwYAIwEIAAs=',
        ).buffer,
        features: {wasm.CoreFeature.simd, wasm.CoreFeature.exceptionHandling},
      );
      final store = wasm.WasmStore();
      final tag = store.tag(
        const wasm.TagDescriptor(parameters: [wasm.ValueKind.v128]),
      );
      final data = ByteData.view(Uint8List(21).buffer, 3, 16)
        ..setUint32(0, 0x7fa12345);
      final vector = store.global(
        const wasm.GlobalDescriptor(value: wasm.ValueKind.v128, mutable: true),
        data,
      );
      data.setUint32(0, 42);
      final instance = store.instantiate(module, {
        'h': {
          'tag': wasm.ImportExportKind.tag(tag),
          'vector': wasm.ImportExportKind.global(vector),
          'echo': wasm.ImportExportKind.function((args) async {
            final copy = args.single as ByteData;
            copy.setUint8(15, 255);
            return copy;
          }),
        },
      });
      final call = _function(instance, 'roundtrip');
      final values = await Future<Object?>.value(call([data])) as List;
      expect((values.first as ByteData).getUint32(0), 0x7fa12345);
      expect((values.last as ByteData).getUint8(15), 255);
      expect(data.getUint8(15), 0);
      final out =
          (instance.exports['out']! as wasm.GlobalImportExportValue).ref
              as wasm.Global<wasm.Vector128, ByteData>;
      out.value.setUint8(15, 0);
      expect(out.value.getUint8(15), 255);
      expect(() => out.value = ByteData(17), throwsArgumentError);
      final error = wasm.Exception(tag, [out.value]);
      out.value = data;
      expect((error.getArg(tag, 0) as ByteData).getUint8(15), 255);
      await expectLater(
        Future<Object?>.sync(() => _function(instance, 'raise')([])),
        throwsA(
          isA<wasm.Exception>().having(
            (e) => (e.getArg(tag, 0) as ByteData).getUint32(0),
            'lane bits',
            42,
          ),
        ),
      );
    },
  );

  test(
    'interpreter uses i64 limits and preserves 64-bit bindings on reimport',
    () {
      // Imports (memory i64 1 3) and (table i64 1 3 externref), then grows both.
      final module = _module(
        'AGFzbQEAAAABCgJgAAJ+fmAAAW8CEgIBaAFtAgUBAwFoAXQBbwUBAwMDAgABBxcEAW0CAAF0AQAEZ3JvdwAABHJlYWQAAQoYAg8AQgFAAEIAJQBCAfwPAAsGAEIBJQAL',
      );
      final store = wasm.WasmStore(maxMemoryBytes: 131072, maxTableElements: 2);
      final value = Object();
      final memory = store.memory(
        const wasm.MemoryDescriptor.i64(initial: 1, maximum: 3),
      );
      final table = store.table(
        const wasm.TableDescriptor<wasm.ExternRef, Object?>.i64(
          wasm.TableKind.externref,
          1,
          3,
        ),
        value,
      );
      wasm.Instance link(wasm.Memory m, wasm.Table t) =>
          store.instantiate(module, {
            'h': {
              'm': wasm.ImportExportKind.memory(m),
              't': wasm.ImportExportKind.table(t),
            },
          });
      final instance = link(memory, table);
      expect(_function(instance, 'grow')([]), [1, 1]);
      expect(table.get(1), same(value));
      expect(memory.buffer.lengthInBytes, 131072);
      final second = link(
        (instance.exports['m']! as wasm.MemoryImportExportValue).ref,
        (instance.exports['t']! as wasm.TableImportExportValue).ref,
      );
      expect(_function(second, 'grow')([]), [-1, -1]);
      expect(_function(second, 'read')([]), same(value));
      final narrow = wasm.WasmStore();
      expect(
        () => link(
          narrow.memory(const wasm.MemoryDescriptor(initial: 1, maximum: 3)),
          table,
        ),
        throwsA(isA<wasm.LinkError>()),
      );
      expect(
        () => link(
          memory,
          narrow.table<wasm.ExternRef, Object?>(
            const wasm.TableDescriptor<wasm.ExternRef, Object?>(
              wasm.TableKind.externref,
              1,
              3,
            ),
          ),
        ),
        throwsA(isA<wasm.LinkError>()),
      );
    },
  );

  test('checks declared memory64 page limits against the address width', () {
    // (memory i64 1 281474976710656): 2^48 pages of 64 KiB.
    expect(
      wasm.Module.imports(_module('AGFzbQEAAAAFCgEFAYCAgICAgEA=')),
      isEmpty,
    );
    expect(
      () => _module('AGFzbQEAAAAFCgEFAYGAgICAgEA='),
      throwsA(isA<wasm.CompileError>()),
    );
  });

  test(
    'memory64 import matching uses the declaration, not the allocator cap',
    () {
      final provider = _module('AGFzbQEAAAAFBgEFAYGABAcFAQFtAgA='); // max 65537
      final consumer = _module('AGFzbQEAAAACCwEBaAFtAgUBgIAE'); // max 65536
      final memory =
          (wasm.Instance(provider).exports['m']!
                  as wasm.MemoryImportExportValue)
              .ref;
      expect(
        () => wasm.Instance(consumer, {
          'h': {'m': wasm.ImportExportKind.memory(memory)},
        }),
        throwsA(isA<wasm.LinkError>()),
      );
      final large = wasm.WasmStore().memory(
        const wasm.MemoryDescriptor.i64(initial: 1, maximum: 65537),
      );
      expect(large.grow(65536), -1);
      expect(large.buffer.lengthInBytes, 65536);
    },
  );

  for (final (name, provider, moved, conflict, expected) in [
    // (ref 0) points to a struct with i32 field. The matching consumer
    // moves it to index 1. The other reuses index 0 for an i64 struct.
    (
      'read',
      'AGFzbQEAAAABCwJfAX8AYAFkAAF/AwIBAQcIAQRyZWFkAAAKCgEIACAA+wIAAAs=',
      'AGFzbQEAAAABEgRgAABfAX8AYAFkAQF/YAABfwIKAQFwBHJlYWQAAgMCAQMHBwEDcnVuAAEKCwEJAEEq+wABEAAL',
      'AGFzbQEAAAABCwJfAX4AYAFkAAF/AgoBAXAEcmVhZAAB',
      42,
    ),
    // Both members of a recursive group must match, including array storage.
    (
      'get',
      'AGFzbQEAAAABEAJOAl8BYwEAXn8BYAABZAADAgECBwcBA2dldAAACgkBBwDQAfsAAAs=',
      'AGFzbQEAAAABFwRgAABOAl8BYwIAXn8BYAABZAFgAAF/AgkBAXADZ2V0AAMDAgEEBwcBA3J1bgABCgsBCQAQAPsCAQDRCw==',
      'AGFzbQEAAAABEAJOAl8BYwEAXn4BYAABZAACCQEBcANnZXQAAg==',
      1,
    ),
  ]) {
    test(
      'linked $name compares referenced types across module index spaces',
      () {
        wasm.Module decode(String bytes) => wasm.Module.interpreted(
          base64Decode(bytes).buffer,
          features: {wasm.CoreFeature.gc},
        );
        final function = _function(wasm.Instance(decode(provider)), name);
        final imports = {
          'p': {name: wasm.ImportExportKind.function(function)},
        };
        expect(
          () => wasm.Instance(decode(conflict), imports),
          throwsA(isA<wasm.LinkError>()),
        );
        final linked = wasm.Instance(decode(moved), imports);
        expect(_function(linked, 'run')([]), expected);
      },
    );
  }

  wasm.Module references(String data) => wasm.Module.interpreted(
    base64Decode(data).buffer,
    features: {wasm.CoreFeature.gc, wasm.CoreFeature.exceptionHandling},
  );

  test('typed tables, globals, payloads and functions share guest objects', () {
    // A mutable (ref 0) global, a nullable table and a tag all use
    // the same struct type with one i32 field.
    final instance = wasm.Instance(
      references(
        'AGFzbQEAAAABGgVfAX8AYAFkAABgAWQAAX9gAW4Bb2ABbwFuAwQDAgMEBAYBYwABAQMNAwEAAQYKAWQAAUEq+wAACwckBgFlBAABZwMAAXQBAARyZWFkAAAEd3JhcAABBnVud3JhcAACChgDCAAgAPsCAAALBgAgAPsbCwYAIAD7Ggs=',
      ),
    );
    final g = (instance.exports['g']! as wasm.GlobalImportExportValue).ref;
    final t = (instance.exports['t']! as wasm.TableImportExportValue).ref;
    final e = (instance.exports['e']! as wasm.TagImportExportValue).ref;
    final value = g.value;
    final bad = _function(
      wasm.Instance(
        references(
          'AGFzbQEAAAABCgJfAX4AYAABZAADAgEBBwcBA25ldwAACgkBBwBCKvsAAAs=',
        ),
      ),
      'new',
    )([]);
    final read = _function(instance, 'read');
    expect(read([value]), 42);
    expect(() => read([bad]), throwsArgumentError);
    expect(() => g.value = null, throwsArgumentError);
    expect(() => g.value = bad, throwsArgumentError);
    expect(g.value, same(value));
    expect(() => t.grow(1, bad), throwsArgumentError);
    expect(t.length, 1);
    t.set(0, value);
    expect(t.get(0), same(value));
    expect(wasm.Exception(e, [value]).getArg(e, 0), same(value));
    expect(() => wasm.Exception(e, [bad]), throwsArgumentError);
    final external = _function(instance, 'wrap')([value]);
    expect(_function(instance, 'unwrap')([external]), same(value));

    final imports = <String, Map<String, wasm.ImportValue>>{
      'p': {
        'g': wasm.ImportExportKind.global(g),
        't': wasm.ImportExportKind.table(t),
        'e': wasm.ImportExportKind.tag(e),
      },
    };
    // Same indices with a different field type must be rejected separately.
    for (final data in [
      'AGFzbQEAAAABBQFfAX4AAgsBAXABdAFjAAEBAw==',
      'AGFzbQEAAAABBQFfAX4AAgkBAXABZwNkAAE=',
      'AGFzbQEAAAABCgJfAX4AYAFkAAACCAEBcAFlBAAB',
    ]) {
      expect(
        () => wasm.Instance(references(data), imports),
        throwsA(isA<wasm.LinkError>()),
      );
    }
    final consumer = wasm.Instance(
      references(
        'AGFzbQEAAAABEQRgAABfAX8AYAFkAQBgAAF/AhoDAXABdAFjAQEBAwFwAWcDZAEBAXABZQQAAgMCAQMHBwEDcnVuAAAKCwEJAEEAJQAjANML',
      ),
      imports,
    );
    expect(_function(consumer, 'run')([]), 1);
  });

  test('a suspended Dart callback can return its typed guest argument', () async {
    final module = references(
      'AGFzbQEAAAABEANfAX8AYAFkAAFkAGAAAX8CCAEBcAJpZAABAwIBAgcIAQRyZWFkAAEKDwENAEEq+wAAEAD7AgAACw==',
    );
    final instance = wasm.Instance(module, {
      'p': {'id': wasm.ImportExportKind.function((args) async => args.single)},
    });
    await expectLater(_function(instance, 'read')([]), completion(42));
  });

  test('call_ref checks the argument signature and nullability at entry', () {
    final instance = wasm.Instance(
      references(
        'AGFzbQEAAAABDwNgAAF/YAABfmABZAABfwMEAwABAgcVAwRnb29kAAADYmFkAAEEY2FsbAACChIDBABBKgsEAEIrCwYAIAAUAAs=',
      ),
    );
    final call = _function(instance, 'call');
    expect(call([_function(instance, 'good')]), 42);
    expect(() => call([_function(instance, 'bad')]), throwsArgumentError);
    expect(() => call([null]), throwsArgumentError);
  });

  test('exnref preserves exception identity across return and throw_ref', () {
    final instance = wasm.Instance(
      references(
        'AGFzbQEAAAABDQNgAABgAWkBaWABaQADAwIBAg0DAQAABxQDAWUEAARlY2hvAAAFcmFpc2UAAQoMAgQAIAALBQAgAAoL',
      ),
    );
    final e = (instance.exports['e']! as wasm.TagImportExportValue).ref;
    final exception = wasm.Exception(e, []);
    expect(_function(instance, 'echo')([exception]), same(exception));
    expect(
      () => _function(instance, 'raise')([exception]),
      throwsA(same(exception)),
    );
  });

  test('interpreter imports retain tag identity across an exception', () {
    final module = wasm.Module.interpreted(
      base64Decode(
        'AGFzbQEAAAABCAJgAX8AYAAAAhUCA2VudgFnA38AA2VudgN0YWcEAAADAgEBBwgBBGZhaWwAAAoIAQYAIwAIAAsACwRuYW1lCwQBAAFl',
      ).buffer,
      features: {wasm.CoreFeature.exceptionHandling},
    );
    final store = wasm.WasmStore();
    final tag = store.tag(
      const wasm.TagDescriptor(parameters: [wasm.ValueKind.i32]),
    );
    final global = store.global(
      const wasm.GlobalDescriptor(value: wasm.ValueKind.i32),
      42,
    );
    final instance = store.instantiate(module, {
      'env': {
        'tag': wasm.ImportExportKind.tag(tag),
        'g': wasm.ImportExportKind.global(global),
      },
    });
    expect(
      () => _function(instance, 'fail')([]),
      throwsA(
        isA<wasm.Exception>().having(
          (error) => error.getArg(tag, 0),
          'value',
          42,
        ),
      ),
    );
    expect(wasm.Exception(tag, [7]).getArg(tag, 0), 7);
  });

  test('shared memory and atomic loads require the threads option', () {
    final bytes = base64Decode(
      'AGFzbQEAAAABBQFgAAF/AwIBAAUEAQMBAQcIAQRyZWFkAAAKCgEIAEEA/hACAAs=',
    ).buffer;
    expect(
      () => wasm.Module.interpreted(bytes),
      throwsA(isA<wasm.CompileError>()),
    );
    final module = wasm.Module.interpreted(
      bytes,
      features: {wasm.CoreFeature.threads},
    );
    expect(_function(wasm.Instance(module), 'read')([]), 0);
  });

  // Imports m.mem. wait32 adds 10 to a nested wait's result so the test
  // observes the caller frame as well as the suspended instruction.
  wasm.Instance atomicGuest(
    wasm.WasmStore store,
    wasm.Memory memory, {
    bool shared = true,
  }) {
    final bytes = base64Decode(
      'AGFzbQEAAAABFQNgA39/fgF/YAN/fn4Bf2ACf38BfwILAQFtA21lbQIDAQIDBQQAAAECBxwDBndhaXQzMgABBndhaXQ2NAACBm5vdGlmeQADCjQEDAAgACABIAL+AQIACw0AQQogACABIAIQAGoLDAAgACABIAL+AgMACwoAIAAgAf4AAgALAA4EbmFtZQEHAQAEd2FpdA==',
    );
    if (!shared) bytes[41] = 1; // Limits flags without the shared bit.
    final module = wasm.Module.interpreted(
      bytes.buffer,
      features: {wasm.CoreFeature.threads},
    );
    return store.instantiate(module, {
      'm': {'mem': wasm.ImportExportKind.memory(memory)},
    });
  }

  test(
    'atomic waits suspend per shared address and resume in FIFO order',
    () async {
      final store = wasm.WasmStore();
      const spec = wasm.MemoryDescriptor(initial: 1, maximum: 2, shared: true);
      final memory = store.memory(spec);
      final first = atomicGuest(store, memory);
      final second = atomicGuest(store, memory);
      final wait32 = _function(first, 'wait32');
      final wait64 = _function(second, 'wait64');
      final notify = _function(second, 'notify');
      final never = -BigInt.one;
      expect(wait32([0, 1, never]), 11);
      expect(wait64([0, BigInt.zero, BigInt.zero]), 2);
      final one = wait32([0, 0, never]) as Future<Object?>;
      final two = wait64([0, BigInt.zero, never]) as Future<Object?>;
      expect(
        _function(atomicGuest(store, store.memory(spec)), 'notify')([0, 1]),
        0,
      );
      expect(notify([4, 1]), 0);
      expect(notify([0, 0]), 0);
      memory.grow(1);
      expect(notify([0, 1]), 1);
      expect(await one, 10);
      expect(notify([0, -1]), 1);
      expect(await two, 0);
      final pending = wait32([4, 0, BigInt.one]) as Future<Object?>;
      expect(await pending, 12);
      expect(notify([4, 1]), 0);
    },
  );

  test('atomic wait traps on unshared memory while notify checks bounds', () {
    final store = wasm.WasmStore();
    final memory = store.memory(
      const wasm.MemoryDescriptor(initial: 1, maximum: 2),
    );
    final guest = atomicGuest(store, memory, shared: false);
    expect(
      () => _function(guest, 'wait32')([0, 1, BigInt.zero]),
      throwsA(predicate((e) => '$e'.contains('shared memory'))),
    );
    final notify = _function(guest, 'notify');
    expect(notify([0, -1]), 0);
    expect(
      () => notify([65536, 1]),
      throwsA(predicate((e) => '$e'.contains('Out-of-bounds'))),
    );
  });

  test('invalid prefixed encodings cannot alias a supported instruction', () {
    for (final bytes in [
      // Atomic load subopcode 0x210 overlaps the prefix in a packed opcode.
      'AGFzbQEAAAABBQFgAAF/AwIBAAUEAQMBAQcIAQRyZWFkAAAKCwEJAEEA/pAEAgAL',
      // The reserved byte of atomic.fence cannot be a padded u32.
      'AGFzbQEAAAABBAFgAAADAgEACggBBgD+A4AACw==',
      // v128.const in a global initializer with subopcode 0x10c.
      'AGFzbQEAAAAGFwF7AP2MAgAAAAAAAAAAAAAAAAAAAAAL',
    ]) {
      expect(
        () => wasm.Module.interpreted(
          base64Decode(bytes).buffer,
          features: {wasm.CoreFeature.threads, wasm.CoreFeature.simd},
        ),
        throwsA(isA<wasm.CompileError>()),
        reason: bytes,
      );
    }
  });

  test('atomic instructions participate in stack validation', () {
    // memory.atomic.wait32 with i32 instead of i64 for the timeout.
    expect(
      () => wasm.Module.interpreted(
        base64Decode(
          'AGFzbQEAAAABBQFgAAF+AwIBAAUEAQMBAgoOAQwAQQBBAEEA/gECAAs=',
        ).buffer,
        features: {wasm.CoreFeature.threads},
      ),
      throwsA(isA<wasm.CompileError>()),
    );
  });

  test('start and later calls share fuel, independently of compilation', () {
    // Both the start function and run contain nop, end.
    final module = _module(
      'AGFzbQEAAAABBAFgAAADAwIAAAcHAQNydW4AAQgBAAoJAgMAAQsDAAELAA4EbmFtZQEHAQAEaW5pdA==',
    );
    final store = wasm.WasmStore(fuel: 4);
    final run = _function(store.instantiate(module), 'run');
    expect(store.remainingFuel, 2);
    expect(run([]), isNull);
    expect(store.remainingFuel, 0);
    expect(() => run([]), throwsA(isA<wasm.WasmLimitError>()));
    expect(
      () => store.instantiate(module),
      throwsA(isA<wasm.WasmLimitError>()),
    );
    expect(_function(wasm.WasmStore().instantiate(module), 'run')([]), isNull);
    expect(() => wasm.WasmStore(fuel: -1), throwsRangeError);
  });

  test('a suspended host call resumes against the same budget', () async {
    // call read, i32.const 1, i32.add, end.
    final module = _module(
      'AGFzbQEAAAABBQFgAAF/AgwBA2VudgRyZWFkAAADAgEABwcBA3J1bgABCgkBBwAQAEEBagsADgRuYW1lAQcBAARyZWFk',
    );
    final store = wasm.WasmStore(fuel: 3);
    final run = _function(
      store.instantiate(module, {
        'env': {'read': wasm.ImportExportKind.function((_) async => 41)},
      }),
      'run',
    );
    await expectLater(run([]), throwsA(isA<wasm.WasmLimitError>()));
    expect(store.remainingFuel, 0);
  });

  test('linear memory and table growth share store quotas across instances', () {
    // grow returns the previous memory and table sizes or -1 on failure.
    final module = _module(
      'AGFzbQEAAAABBgFgAAJ/fwMCAQAEBAFwAAIFAwEAAQcUAwNtZW0CAAN0YWIBAARncm93AAAKDwENAEEBQADQcEEB/A8ACw==',
    );
    final store = wasm.WasmStore(
      maxMemoryBytes: 3 * 65536,
      maxTableElements: 5,
    );
    final a = store.instantiate(module);
    final b = store.instantiate(module);
    expect(_function(a, 'grow')([]), [1, 2]);
    expect(_function(b, 'grow')([]), [-1, -1]);
    final memory = (a.exports['mem']! as wasm.MemoryImportExportValue).ref;
    final table = (a.exports['tab']! as wasm.TableImportExportValue).ref;
    expect(memory.grow(1), -1);
    expect(() => table.grow(1), throwsRangeError);
    expect(
      () => store.instantiate(module),
      throwsA(isA<wasm.WasmLimitError>()),
    );
    expect(
      () => wasm.WasmStore(maxTableElements: 1).instantiate(module),
      throwsA(isA<wasm.WasmLimitError>()),
    );
  });

  test('controlled imports are charged once and stay bound to their store', () {
    final module = _module(
      'AGFzbQEAAAABBgFgAAJ/fwIdAgNlbnYGbWVtb3J5AgABA2VudgV0YWJsZQFwAAEDAgEABwgBBHNpemUAAAoJAQcAPwD8EAAL',
    );
    final store = wasm.WasmStore(maxMemoryBytes: 65536, maxTableElements: 1);
    final memory = store.memory(const wasm.MemoryDescriptor(initial: 1));
    final table = store.table(
      const wasm.TableDescriptor(wasm.TableKind.funcref, 1),
    );
    final wasm.Imports imports = {
      'env': {
        'memory': wasm.ImportExportKind.memory(memory),
        'table': wasm.ImportExportKind.table(table),
      },
    };
    expect(_function(store.instantiate(module, imports), 'size')([]), [1, 1]);
    expect(memory.grow(1), -1);
    expect(() => table.grow(1), throwsRangeError);
    expect(
      () => wasm.WasmStore(maxMemoryBytes: 65536).instantiate(module, imports),
      throwsA(isA<wasm.LinkError>()),
    );
  });

  test('deep callers resume in order after one asynchronous host call', () async {
    // run(n) calls run(n-1) and then adds one. Only run(0) calls the host.
    final module = _module(
      'AGFzbQEAAAABCgJgAAF/YAF/AX8CBwEBaAFmAAADAgEBBwcBA3J1bgABChYBFAAgAAR/IABBAWsQAUEBagUQAAsLABIEbmFtZQELAgABZgEFY291bnQ=',
    );
    final store = wasm.WasmStore(maxCallDepth: 20001);
    var calls = 0;
    final instance = store.instantiate(module, {
      'h': {'f': wasm.ImportExportKind.function((_) async => ++calls)},
    });
    expect(
      await (_function(instance, 'run')([20000]) as Future<Object?>),
      20001,
    );
    expect(calls, 1);
  });

  test(
    'tail calls replace the active instance without using host stack',
    () async {
      // Two instances bounce between each other's table entries until n == 0.
      final module = _module(
        'AGFzbQEAAAABBwFgAn9/AX8CCQEBaAF0AXAAAgMCAQAHBwEDcnVuAAAKGgEYACAABEAgAEEBayABQQFzIAETAAALIAELAAsEbmFtZQQEAQABdA==',
      );
      final store = wasm.WasmStore(maxCallDepth: 0);
      final table = store.table(
        const wasm.TableDescriptor(wasm.TableKind.funcref, 2),
      );
      wasm.WasmFunction link() => _function(
        store.instantiate(module, {
          'h': {'t': wasm.ImportExportKind.table(table)},
        }),
        'run',
      );
      final first = link();
      table.set(0, first);
      table.set(1, link());
      expect(await Future<Object?>.value(first([20001, 1])), 0);
    },
  );

  test('call depth measures live guest frames', () {
    final module = _module(
      'AGFzbQEAAAABBgFgAX8BfwMCAQAHCAEEZG93bgAAChYBFAAgAAR/IABBAWsQAEEBagVBAAsLAA0EbmFtZQEGAQADZmli',
    );
    final instance = wasm.WasmStore(maxCallDepth: 2).instantiate(module);
    final down = _function(instance, 'down');
    expect(down([2]), 2);
    expect(() => down([3]), throwsA(isA<wasm.WasmLimitError>()));
  });
}
