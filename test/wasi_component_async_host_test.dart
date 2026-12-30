import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/src/component/async_host.dart';
import 'package:wasd/src/component/async_values.dart';
import 'package:wasd/src/component/error_context.dart';
import 'package:wasd/src/component/waitable_set.dart';
import 'package:wasd/src/component/model.dart';
import 'package:wasd/src/wasm/memory.dart';

import 'support/component_fixtures.dart' as component_fixtures;
import 'support/runtime_environment.dart';

void main() {
  for (final mode in ['empty', 'zero', 'prefix', 'pending']) {
    for (final viaProgram in [false, true]) {
      test(
        'cancelled producer memory read: $mode program=$viaProgram',
        () async {
          final component = Component.decode(_streamU32TypeComponentBytes());
          final host = ComponentAsyncHost()
            ..defineStreamTypeFromComponent<int>(component, 0, 'cancelled');
          final stream = ComponentStream<int>('cancelled');
          final memory = Memory(const MemoryDescriptor(initial: 1));
          final data = ByteData.view(memory.buffer)
            ..setUint32(32, 0x12345678, Endian.little);
          try {
            await host.table.runScoped(() async {
              final handle = host.lowerReadableEndpoint(0, stream.readable);
              final operation = host.bindCanonicalDefinition(
                _asyncDefinition(ComponentCanonicalKind.streamRead),
              );
              final program = ComponentCanonicalAsyncHandleProgram(
                operations: [operation],
              );
              Future<int> read(int count) => viaProgram
                  ? program
                        .invokeWithMemoryAsync(0, memory, [handle, 32, count])
                        .then((value) => value! as int)
                  : operation
                        .streamReadHandleToMemoryWhenAvailable(
                          handle,
                          memory,
                          32,
                          count,
                        )
                        .then((value) => value.packedResult);
              if (mode == 'prefix') stream.writable.write(41);
              if (mode != 'pending') stream.writable.cancel();
              if (mode == 'empty') {
                expect(
                  operation
                      .streamReadHandleToMemory(handle, memory, 32, 1)
                      .packedResult,
                  2,
                );
              }
              final pending = read(mode == 'zero' ? 0 : 1);
              if (mode == 'pending') stream.writable.cancel();
              expect(await pending, switch (mode) {
                'zero' => 0,
                'prefix' => 16,
                _ => 2,
              });
              expect(
                data.getUint32(32, Endian.little),
                mode == 'prefix' ? 41 : 0x12345678,
              );
              if (mode == 'zero' || mode == 'prefix') expect(await read(1), 2);
              expect(stream.readable.requireCopyIdle, returnsNormally);
            });
          } finally {
            stream.readable.dispose();
            stream.writable.dispose();
          }
          expect(host.table.activeCount, 0);
        },
      );
    }
  }

  for (final queued in [false, true]) {
    test(
      'read allocation failures stay asynchronous: queued=$queued',
      () async {
        final component = Component.decode(_streamStringTypeComponentBytes());
        final host = ComponentAsyncHost()
          ..defineStreamTypeFromComponent<String>(component, 0, 'strings');
        final stream = ComponentStream<String>('strings');
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final failure = StateError('allocator sentinel');
        final originalStack = StackTrace.fromString('allocator original stack');
        try {
          await host.table.runScoped(() async {
            final handle = host.lowerReadableEndpoint(0, stream.readable);
            final operation = host.bindCanonicalDefinition(
              _asyncDefinition(ComponentCanonicalKind.streamRead),
            );
            if (queued) stream.writable.write('go');
            late Future<ComponentAsyncCopyResult> pending;
            expect(() {
              pending = operation.streamReadHandleToMemoryWhenAvailable(
                handle,
                memory,
                32,
                1,
                (_, _, _, _) =>
                    Error.throwWithStackTrace(failure, originalStack),
              );
            }, returnsNormally);
            Object? observed;
            StackTrace? observedStack;
            final settled = pending.then<void>(
              (_) => fail('ordinary errors must not become copy results'),
              onError: (Object error, StackTrace stack) {
                observed = error;
                observedStack = stack;
              },
            );
            if (!queued) stream.writable.write('go');
            await settled;
            expect(observed, same(failure));
            expect(observedStack.toString(), originalStack.toString());
            expect(stream.readable.requireCopyIdle, returnsNormally);
          });
        } finally {
          stream.readable.dispose();
          stream.writable.dispose();
        }
        expect(host.table.activeCount, 0);
      },
    );
  }

  for (final mode in ['queued read', 'pending read', 'write source']) {
    test('canonical Object registry copies a host int stream: $mode', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      final host = ComponentAsyncHost()
        ..defineStreamTypeFromComponent<Object?>(component, 0, 'u32');
      final stream = ComponentStream<int>(
        'host ints',
        maxBufferedElements: mode == 'pending read' ? 0 : null,
      );
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(0, 41, Endian.little);
      data.setUint32(4, 42, Endian.little);
      try {
        await host.table.runScoped(() async {
          final read = host.bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamRead),
          );
          final write = host.bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamWrite),
          );
          if (mode == 'write source') {
            expect(
              write
                  .streamWriteFromMemory(stream.writable, memory, 0, 2)
                  .packedResult,
              32,
            );
            expect(stream.readable.read(2), [41, 42]);
          } else {
            final handle = host.lowerReadableEndpoint(0, stream.readable);
            if (mode == 'queued read') {
              stream.writable.writeAll([41, 42]);
              expect(
                read
                    .streamReadHandleToMemory(handle, memory, 16, 2)
                    .packedResult,
                32,
              );
            } else {
              final pending = read.streamReadHandleToMemoryWhenAvailable(
                handle,
                memory,
                16,
                2,
              );
              final sending = stream.writable.writeWhenAvailable([41, 42]);
              expect((await pending).packedResult, 32);
              await sending;
            }
            expect(data.getUint32(16, Endian.little), 41);
            expect(data.getUint32(20, Endian.little), 42);
          }
        });
      } finally {
        stream.readable.dispose();
        stream.writable.dispose();
      }
      expect(host.table.activeCount, 0);
    });
  }

  test('equivalent async types retain each descriptor allocation policy', () {
    final owner = ComponentAsyncHost();
    final component = Component.decode(
      component_fixtures.duplicateU32StreamTypeComponentBytes(),
    );
    final dropped = <int>[];
    final discarded = <(int, Object?)>[];
    final scoped = owner.createAsyncValueBindingSet<Object?>(
      owner.componentAsyncValueBindings(component),
      nameForBinding: (b) => 'alias-${b.componentTypeIndex}',
      maxBufferedElementsForStream: (b) => b.componentTypeIndex == 0 ? 0 : 2,
      onDrop: (b) => dropped.add(b.componentTypeIndex),
      onDiscard: (b, value) => discarded.add((b.componentTypeIndex, value)),
    );
    for (final index in [0, 1]) {
      final handles = scoped
          .bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamNew, index),
          )
          .streamNewHandles();
      final endpoint =
          scoped.liftReadableEndpoint(1 - index, handles.readable)
              as ComponentReadableStream<Object?>;
      final write = scoped.bindCanonicalDefinition(
        _asyncDefinition(ComponentCanonicalKind.streamWrite, 1 - index),
      );
      if (index == 0) {
        expect(
          () => write.streamWriteHandle(handles.writable, [42]),
          throwsStateError,
        );
        expect(discarded, isEmpty);
      } else {
        expect(write.streamWriteHandle(handles.writable, [42, 43]), 2);
        expect(endpoint.read(1), [42]);
      }
      endpoint.dispose();
      scoped
          .bindCanonicalDefinition(
            _asyncDefinition(
              ComponentCanonicalKind.streamDropWritable,
              1 - index,
            ),
          )
          .streamDropWritableHandle(handles.writable);
    }
    expect(dropped, [0, 1]);
    expect(discarded, [(1, 43)]);
    expect(owner.table.activeCount, 0);
  });

  test('resource-bearing payload indexes keep independent backing', () {
    final owner = ComponentAsyncHost();
    final component = Component.decode(
      Uint8List.fromList([
        0x00, 0x61, 0x73, 0x6d, 0x0d, 0x00, 0x01, 0x00,
        0x07, 0x14, 0x07,
        0x3f, 0x7f, 0x00, // resource A
        0x3f, 0x7f, 0x00, // resource B
        0x69, 0x00, // own<A>
        0x69, 0x01, // own<B>
        0x66, 0x01, 0x02, // stream<own<A>>
        0x66, 0x01, 0x02, // equivalent stream<own<A>>
        0x66, 0x01, 0x03, // stream<own<B>>
      ]),
    );
    expect(component.validate(), isEmpty);
    final scoped = owner.createAsyncValueBindingSet<Object?>(
      owner.componentAsyncValueBindings(component),
    );
    final a = scoped
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamNew, 4),
        )
        .streamNewHandles();
    final b = scoped
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamNew, 6),
        )
        .streamNewHandles();
    final dropEquivalent = scoped.bindCanonicalDefinition(
      _asyncDefinition(ComponentCanonicalKind.streamDropReadable, 5),
    );
    expect(
      () => dropEquivalent.streamDropReadableHandle(b.readable),
      throwsStateError,
    );
    expect(
      () => dropEquivalent.streamDropReadableHandle(a.readable),
      throwsStateError,
    );
    scoped
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamDropReadable, 4),
        )
        .streamDropReadableHandle(a.readable);
    scoped
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamDropWritable, 4),
        )
        .streamDropWritableHandle(a.writable);
    scoped
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamDropReadable, 6),
        )
        .streamDropReadableHandle(b.readable);
    scoped
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamDropWritable, 6),
        )
        .streamDropWritableHandle(b.writable);
    expect(owner.table.activeCount, 0);
  });

  test('instance registries transfer the same endpoint and clean aliases', () {
    final owner = ComponentAsyncHost();
    final component = Component.decode(
      component_fixtures.canonicalU32StreamMemoryComponentBytes(),
    );
    final descriptors = owner.componentAsyncValueBindings(component);
    var drops = 0;
    final a = owner.createAsyncValueBindingSet<Object?>(
      descriptors,
      onDrop: (_) => drops++,
    );
    final b = owner.createAsyncValueBindingSet<Object?>(descriptors);
    final handles = a
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamNew),
        )
        .streamNewHandles();
    final endpoint =
        a.liftReadableEndpoint(0, handles.readable)
            as ComponentReadableStream<Object?>;
    expect(owner.table.contains(handles.readable), isFalse);
    expect(owner.waitableForHandle(handles.readable), isNull);
    final transferred = b.lowerReadableEndpoint(0, endpoint);
    expect(b.liftReadableEndpoint(0, transferred), same(endpoint));
    expect(owner.waitableForHandle(transferred), isNull);
    a
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamWrite),
        )
        .streamWriteHandle(handles.writable, [42]);
    expect(endpoint.read(1), [42]);
    endpoint.drop();
    a
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamDropWritable),
        )
        .streamDropWritableHandle(handles.writable);
    expect(drops, 1);
    expect(owner.table.activeCount, 0);
  });

  test('local registry never falls back to a legacy type index', () {
    final owner = ComponentAsyncHost()..defineFutureType<Object?>(7, 'legacy');
    final component = Component.decode(
      component_fixtures.canonicalU32StreamMemoryComponentBytes(),
    );
    final scoped = owner.createAsyncValueBindingSet<Object?>(
      owner.componentAsyncValueBindings(component),
    );
    final future = ComponentFuture<Object?>('host');
    expect(() => scoped.lowerReadableEndpoint(7, future), throwsStateError);
    expect(() => scoped.liftReadableEndpoint(7, 1), throwsStateError);
    expect(
      () => scoped.bindCanonicalDefinition(
        _asyncDefinition(ComponentCanonicalKind.futureNew, 7),
      ),
      throwsStateError,
    );
    expect(owner.table.activeCount, 0);
    future.readable.dispose();
    future.writable.dispose();
  });

  test('local metadata failures allocate no nominal types or handles', () {
    final owner = ComponentAsyncHost();
    final component = Component.decode(
      component_fixtures.duplicateU32StreamTypeComponentBytes(),
    );
    final descriptors = owner.componentAsyncValueBindings(component);
    var metadataCalls = 0;
    var drops = 0;
    var discards = 0;
    final before = owner.table.defineType<Object>('before').id;
    expect(
      () => owner.createAsyncValueBindingSet<Object?>(
        [descriptors.first, descriptors.first],
        nameForBinding: (_) {
          metadataCalls++;
          return 'unused';
        },
      ),
      throwsStateError,
    );
    expect(metadataCalls, 0);
    final failure = StateError('second buffering callback');
    expect(
      () => owner.createAsyncValueBindingSet<Object?>(
        descriptors,
        maxBufferedElementsForStream: (_) {
          if (++metadataCalls == 2) throw failure;
          return 0;
        },
        onDrop: (_) => drops++,
        onDiscard: (_, _) => discards++,
      ),
      throwsA(same(failure)),
    );
    expect(
      () => owner.createAsyncValueBindingSet<Object?>(
        descriptors,
        maxBufferedElementsForStream: (_) => -1,
      ),
      throwsRangeError,
    );
    expect(owner.table.defineType<Object>('after').id, before + 1);
    expect(owner.table.activeCount, 0);
    expect(drops, 0);
    expect(discards, 0);
  });

  test('instance sets retain distinct backing endpoint types', () {
    final owner = ComponentAsyncHost();
    final component = Component.decode(
      component_fixtures.canonicalU32StreamMemoryComponentBytes(),
    );
    final descriptors = owner.componentAsyncValueBindings(component);
    expect(descriptors.single.componentTypeIndex, 0);
    final a = owner.createAsyncValueBindingSet<Object?>(
      descriptors,
      nameForBinding: (_) => 'same-debug-name',
    );
    final b = owner.createAsyncValueBindingSet<Object?>(
      descriptors,
      nameForBinding: (_) => 'same-debug-name',
    );
    final ah = a
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamNew),
        )
        .streamNewHandles();
    final bh = b
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamNew),
        )
        .streamNewHandles();
    final dropA = a.bindCanonicalDefinition(
      _asyncDefinition(ComponentCanonicalKind.streamDropReadable),
    );
    final dropB = b.bindCanonicalDefinition(
      _asyncDefinition(ComponentCanonicalKind.streamDropReadable),
    );
    expect(() => dropA.streamDropReadableHandle(bh.readable), throwsStateError);
    expect(() => dropB.streamDropReadableHandle(ah.readable), throwsStateError);
    expect(owner.table.activeCount, 4);
    dropA.streamDropReadableHandle(ah.readable);
    dropB.streamDropReadableHandle(bh.readable);
    a
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamDropWritable),
        )
        .streamDropWritableHandle(ah.writable);
    b
        .bindCanonicalDefinition(
          _asyncDefinition(ComponentCanonicalKind.streamDropWritable),
        )
        .streamDropWritableHandle(bh.writable);
    expect(owner.table.activeCount, 0);
    // A set lookup may not fall back to an owner's unrelated legacy index.
    expect(
      () => a.bindCanonicalDefinition(
        _asyncDefinition(ComponentCanonicalKind.futureNew),
      ),
      throwsStateError,
    );
  });

  test(
    'local factory failure leaves legacy and other instance bindings intact',
    () {
      final owner = ComponentAsyncHost()..defineStreamType<int>(7, 'legacy');
      final component = Component.decode(
        component_fixtures.duplicateU32StreamTypeComponentBytes(),
      );
      final descriptors = owner.componentAsyncValueBindings(component);
      expect(descriptors, hasLength(2));
      var names = 0;
      final failure = StateError('second metadata callback failed');
      expect(
        () => owner.createAsyncValueBindingSet<Object?>(
          descriptors,
          nameForBinding: (_) {
            if (++names == 2) throw failure;
            return 'prepared-only';
          },
        ),
        throwsA(same(failure)),
      );
      expect(names, 2);
      expect(owner.table.activeCount, 0);
      // Same actual descriptors must now bind successfully in a fresh set.
      final good = owner.createAsyncValueBindingSet<Object?>(descriptors);
      final h = good
          .bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamNew),
          )
          .streamNewHandles();
      good
          .bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamDropReadable),
          )
          .streamDropReadableHandle(h.readable);
      good
          .bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamDropWritable),
          )
          .streamDropWritableHandle(h.writable);
      final legacy = owner
          .bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamNew, 7),
          )
          .streamNewHandles();
      owner
          .bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamDropReadable, 7),
          )
          .streamDropReadableHandle(legacy.readable);
      owner
          .bindCanonicalDefinition(
            _asyncDefinition(ComponentCanonicalKind.streamDropWritable, 7),
          )
          .streamDropWritableHandle(legacy.writable);
      expect(owner.table.activeCount, 0);
    },
  );

  group('ComponentAsyncHost', () {
    test('binds decoded canonical backpressure definitions', () {
      final component = Component.decode(_canonicalBackpressureBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      final program = host.bindCanonicalDefinitions(component);

      expect(program.operations.map((operation) => operation.kind), [
        ComponentCanonicalKind.backpressureInc,
        ComponentCanonicalKind.backpressureDec,
      ]);

      expect(program.invoke(0, const <Object?>[]), 1);
      expect(host.backpressure.isActive, isTrue);
      expect(program.invoke(1, const <Object?>[]), 0);
      expect(host.backpressure.isActive, isFalse);
      expect(() => program.invoke(1, const <Object?>[]), throwsStateError);
    });

    test('rejects the removed canonical backpressure.set opcode', () {
      expect(
        () => Component.decode(_deprecatedCanonicalBackpressureSetBytes()),
        throwsFormatException,
      );
    });

    test(
      'packs endpoint handles as canonical i64 bit patterns',
      () {
        final handles = ComponentAsyncEndpointHandles(
          readable: 0xffffffff,
          writable: 0x80000000,
        );

        expect(handles.packed, isNegative);

        final signed = ComponentAsyncEndpointHandles.unpack(handles.packed);
        expect(signed.readable, 0xffffffff);
        expect(signed.writable, 0x80000000);

        final unsigned = ComponentAsyncEndpointHandles.unpack(
          handles.packed.toUnsigned(64),
        );
        expect(unsigned.readable, 0xffffffff);
        expect(unsigned.writable, 0x80000000);

        expect(
          () =>
              ComponentAsyncEndpointHandles(readable: 0x100000000, writable: 1),
          throwsRangeError,
        );
        expect(ComponentAsyncEndpointHandles.unpack(-1).readable, 0xffffffff);
        expect(ComponentAsyncEndpointHandles.unpack(-1).writable, 0xffffffff);
      },
      skip: isNodeJsRuntime || isBrowserJsRuntime
          ? 'Dart JS int cannot precisely represent full-width i64 handles.'
          : false,
    );

    test('binds decoded canonical stream definitions as a program', () {
      final component = Component.decode(_canonicalStreamProgramBytes());
      expect(component.validate(), isEmpty);
      final dropped = <String>[];
      final host = ComponentAsyncHost();
      host.defineStreamType<int>(
        0,
        'numbers',
        onDrop: () => dropped.add('numbers'),
      );

      final program = host.bindCanonicalDefinitions(component);

      expect(program.operations.map((operation) => operation.kind), [
        ComponentCanonicalKind.streamNew,
        ComponentCanonicalKind.streamRead,
        ComponentCanonicalKind.streamWrite,
        ComponentCanonicalKind.streamCancelRead,
        ComponentCanonicalKind.streamCancelWrite,
        ComponentCanonicalKind.streamDropReadable,
        ComponentCanonicalKind.streamDropWritable,
      ]);

      final stream = program.invoke(0, const <Object?>[]);
      expect(stream, isA<ComponentStream<int>>());
      final typedStream = stream! as ComponentStream<int>;

      expect(
        program.invoke(2, <Object?>[
          typedStream.writable,
          <int>[1, 2, 3],
        ]),
        3,
      );
      expect(program.invoke(1, <Object?>[typedStream.readable, 2]), <int>[
        1,
        2,
      ]);
      expect(program.invoke(1, <Object?>[typedStream.readable, 4]), <int>[3]);

      expect(program.invoke(5, <Object?>[typedStream.readable]), isNull);
      expect(dropped, isEmpty);
      expect(program.invoke(6, <Object?>[typedStream.writable]), isNull);
      expect(dropped, <String>['numbers']);
    });

    test(
      'awaits pending stream reads through async program invocation',
      () async {
        final component = Component.decode(_canonicalStreamProgramBytes());
        expect(component.validate(), isEmpty);
        final host = ComponentAsyncHost();
        host.defineStreamType<int>(0, 'numbers');
        final program = host.bindCanonicalDefinitions(component);
        final stream =
            program.invoke(0, const <Object?>[])! as ComponentStream<int>;
        var completed = false;

        final pending = program.invokeAsync(1, <Object?>[stream.readable, 2])
          ..then((_) {
            completed = true;
          });
        await Future<void>.delayed(Duration.zero);

        expect(completed, isFalse);

        expect(
          program.invoke(2, <Object?>[
            stream.writable,
            <int>[1, 2, 3],
          ]),
          3,
        );

        await expectLater(pending, completion(<int>[1, 2]));
        expect(completed, isTrue);
        expect(program.invoke(1, <Object?>[stream.readable, 2]), <int>[3]);
      },
    );

    test('invokes decoded canonical stream definitions with handles', () {
      final component = Component.decode(_canonicalStreamProgramBytes());
      expect(component.validate(), isEmpty);
      final dropped = <String>[];
      final host = ComponentAsyncHost();
      host.defineStreamType<int>(
        0,
        'numbers',
        onDrop: () => dropped.add('numbers'),
      );

      final program = host.bindCanonicalDefinitionsToHandles(component);
      final handles = program.invoke(0, const <Object?>[]);

      expect(handles, isA<int>());
      final streamHandles = _unpackHandles(handles);
      expect(host.table.activeCount, 2);
      expect(
        program.invoke(2, <Object?>[
          streamHandles.writable,
          <int>[5, 8, 13],
        ]),
        3,
      );
      expect(program.invoke(1, <Object?>[streamHandles.readable, 2]), <int>[
        5,
        8,
      ]);
      expect(
        () => program.invoke(1, <Object?>[streamHandles.writable, 1]),
        throwsStateError,
      );

      expect(program.invoke(5, <Object?>[streamHandles.readable]), isNull);
      expect(host.table.activeCount, 1);
      expect(dropped, isEmpty);
      expect(program.invoke(6, <Object?>[streamHandles.writable]), isNull);
      expect(host.table.activeCount, 0);
      expect(dropped, <String>['numbers']);
      expect(
        () => program.invoke(1, <Object?>[streamHandles.readable, 1]),
        throwsStateError,
      );
    });

    test(
      'awaits pending stream reads through async handle invocation',
      () async {
        final component = Component.decode(_canonicalStreamProgramBytes());
        expect(component.validate(), isEmpty);
        final host = ComponentAsyncHost();
        host.defineStreamType<int>(0, 'numbers');

        final program = host.bindCanonicalDefinitionsToHandles(component);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        var completed = false;

        final pending = program.invokeAsync(1, <Object?>[handles.readable, 2])
          ..then((_) {
            completed = true;
          });
        await Future<void>.delayed(Duration.zero);

        expect(completed, isFalse);
        expect(
          () => program.invoke(5, <Object?>[handles.readable]),
          throwsStateError,
        );

        expect(
          program.invoke(2, <Object?>[
            handles.writable,
            <int>[1, 2, 3],
          ]),
          3,
        );

        await expectLater(pending, completion(<int>[1, 2]));
        expect(completed, isTrue);
        expect(program.invoke(1, <Object?>[handles.readable, 2]), <int>[3]);
        expect(program.invoke(5, <Object?>[handles.readable]), isNull);
        expect(program.invoke(6, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('borrows stream endpoint handles during handle-backed writes', () {
      final component = Component.decode(_canonicalStreamProgramBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamType<int>(0, 'numbers');

      final program = host.bindCanonicalDefinitionsToHandles(component);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final values = _DropDuringIteration(
        onFirstValue: () {
          expect(
            () => program.invoke(6, <Object?>[handles.writable]),
            throwsStateError,
          );
        },
      );

      expect(program.invoke(2, <Object?>[handles.writable, values]), 2);
      expect(program.invoke(1, <Object?>[handles.readable, 2]), <int>[1, 2]);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test(
      'awaits bounded stream write capacity through async program invocation',
      () async {
        final component = Component.decode(_canonicalStreamProgramBytes());
        expect(component.validate(), isEmpty);
        final host = ComponentAsyncHost();
        host.defineStreamType<int>(0, 'numbers', maxBufferedElements: 2);
        final program = host.bindCanonicalDefinitions(component);
        final stream =
            program.invoke(0, const <Object?>[])! as ComponentStream<int>;

        expect(
          program.invoke(2, <Object?>[
            stream.writable,
            <int>[1, 2],
          ]),
          2,
        );

        var completed = false;
        final pending =
            program.invokeAsync(2, <Object?>[
              stream.writable,
              <int>[3, 4],
            ])..then((_) {
              completed = true;
            });
        await Future<void>.delayed(Duration.zero);

        expect(completed, isFalse);
        expect(program.invoke(1, <Object?>[stream.readable, 1]), <int>[1]);

        await expectLater(pending, completion(1));
        expect(completed, isTrue);
        expect(program.invoke(1, <Object?>[stream.readable, 4]), <int>[2, 3]);
      },
    );

    test(
      'borrows bounded stream write handles until async write completes',
      () async {
        final component = Component.decode(_canonicalStreamProgramBytes());
        expect(component.validate(), isEmpty);
        final host = ComponentAsyncHost();
        host.defineStreamType<int>(0, 'numbers', maxBufferedElements: 2);

        final program = host.bindCanonicalDefinitionsToHandles(component);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

        expect(
          program.invoke(2, <Object?>[
            handles.writable,
            <int>[1, 2],
          ]),
          2,
        );

        final pending = program.invokeAsync(2, <Object?>[
          handles.writable,
          <int>[3],
        ]);
        await Future<void>.delayed(Duration.zero);

        expect(
          () => program.invoke(6, <Object?>[handles.writable]),
          throwsStateError,
        );
        expect(program.invoke(1, <Object?>[handles.readable, 1]), <int>[1]);

        await expectLater(pending, completion(1));
        expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      },
    );

    test('binds decoded unit stream definitions as a program', () {
      final component = Component.decode(_canonicalStreamProgramBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<Object?>(component, 0, 'ticks');
      final program = host.bindCanonicalDefinitions(component);
      final stream =
          program.invoke(0, const <Object?>[])! as ComponentStream<Object?>;

      expect(
        program.invoke(2, <Object?>[
          stream.writable,
          <Object?>[null, null],
        ]),
        2,
      );
      expect(program.invoke(1, <Object?>[stream.readable, 1]), <Object?>[null]);
      expect(
        () => program.invoke(2, <Object?>[
          stream.writable,
          <Object?>[1],
        ]),
        throwsStateError,
      );
    });

    test('binds decoded canonical future definitions as a program', () {
      final component = Component.decode(_canonicalFutureProgramBytes());
      expect(component.validate(), isEmpty);
      final dropped = <String>[];
      final host = ComponentAsyncHost();
      host.defineFutureType<String>(
        0,
        'message',
        onDrop: () => dropped.add('message'),
      );

      final program = host.bindCanonicalDefinitions(component);

      expect(program.operations.map((operation) => operation.kind), [
        ComponentCanonicalKind.futureNew,
        ComponentCanonicalKind.futureRead,
        ComponentCanonicalKind.futureWrite,
        ComponentCanonicalKind.futureCancelRead,
        ComponentCanonicalKind.futureCancelWrite,
        ComponentCanonicalKind.futureDropReadable,
        ComponentCanonicalKind.futureDropWritable,
      ]);

      final future = program.invoke(0, const <Object?>[]);
      expect(future, isA<ComponentFuture<String>>());
      final typedFuture = future! as ComponentFuture<String>;

      expect(
        program.invoke(2, <Object?>[typedFuture.writable, 'ready']),
        isA<ComponentAsyncCopyResult>().having(
          (result) => result.status,
          'status',
          ComponentAsyncCopyStatus.completed,
        ),
      );
      expect(program.invoke(1, <Object?>[typedFuture.readable]), 'ready');
      expect(
        () => program.invoke(1, <Object?>[typedFuture.readable]),
        throwsStateError,
      );
      expect(program.invoke(5, <Object?>[typedFuture.readable]), isNull);
      expect(dropped, isEmpty);
      expect(program.invoke(6, <Object?>[typedFuture.writable]), isNull);
      expect(dropped, <String>['message']);
    });

    test(
      'awaits pending future reads through async program invocation',
      () async {
        final component = Component.decode(_canonicalFutureProgramBytes());
        expect(component.validate(), isEmpty);
        final host = ComponentAsyncHost();
        host.defineFutureType<String>(0, 'message');
        final program = host.bindCanonicalDefinitions(component);
        final future =
            program.invoke(0, const <Object?>[])! as ComponentFuture<String>;
        var completed = false;

        final pending = program.invokeAsync(1, <Object?>[future.readable])
          ..then((_) {
            completed = true;
          });
        await Future<void>.delayed(Duration.zero);

        expect(completed, isFalse);

        expect(
          program.invoke(2, <Object?>[future.writable, 'ready']),
          isA<ComponentAsyncCopyResult>().having(
            (result) => result.status,
            'status',
            ComponentAsyncCopyStatus.completed,
          ),
        );

        await expectLater(pending, completion('ready'));
        expect(completed, isTrue);
      },
    );

    test('invokes decoded canonical future definitions with handles', () {
      final component = Component.decode(_canonicalFutureProgramBytes());
      expect(component.validate(), isEmpty);
      final dropped = <String>[];
      final host = ComponentAsyncHost();
      host.defineFutureType<String>(
        0,
        'message',
        onDrop: () => dropped.add('message'),
      );

      final program = host.bindCanonicalDefinitionsToHandles(component);
      final handles = program.invoke(0, const <Object?>[]);

      expect(handles, isA<int>());
      final futureHandles = _unpackHandles(handles);
      expect(host.table.activeCount, 2);
      expect(
        program.invoke(2, <Object?>[futureHandles.writable, 'ready']),
        isA<ComponentAsyncCopyResult>().having(
          (result) => result.status,
          'status',
          ComponentAsyncCopyStatus.completed,
        ),
      );
      expect(program.invoke(1, <Object?>[futureHandles.readable]), 'ready');
      expect(
        () => program.invoke(1, <Object?>[futureHandles.readable]),
        throwsStateError,
      );
      expect(
        () => program.invoke(1, <Object?>[futureHandles.writable]),
        throwsStateError,
      );

      expect(program.invoke(5, <Object?>[futureHandles.readable]), isNull);
      expect(host.table.activeCount, 1);
      expect(dropped, isEmpty);
      expect(program.invoke(6, <Object?>[futureHandles.writable]), isNull);
      expect(host.table.activeCount, 0);
      expect(dropped, <String>['message']);
    });

    test(
      'awaits pending future reads through async handle invocation',
      () async {
        final component = Component.decode(_canonicalFutureProgramBytes());
        expect(component.validate(), isEmpty);
        final host = ComponentAsyncHost();
        host.defineFutureType<String>(0, 'message');
        final program = host.bindCanonicalDefinitionsToHandles(component);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        var completed = false;

        final pending = program.invokeAsync(1, <Object?>[handles.readable])
          ..then((_) {
            completed = true;
          });
        await Future<void>.delayed(Duration.zero);

        expect(completed, isFalse);
        await expectLater(
          program.invokeAsync(1, <Object?>[handles.readable]),
          throwsStateError,
        );
        expect(
          () => program.invoke(5, <Object?>[handles.readable]),
          throwsStateError,
        );

        expect(
          program.invoke(2, <Object?>[handles.writable, 'ready']),
          isA<ComponentAsyncCopyResult>().having(
            (result) => result.status,
            'status',
            ComponentAsyncCopyStatus.completed,
          ),
        );

        await expectLater(pending, completion('ready'));
        expect(completed, isTrue);
        expect(program.invoke(5, <Object?>[handles.readable]), isNull);
        expect(program.invoke(6, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('requires a handle-backed future write before dropping', () {
      final component = Component.decode(_canonicalFutureProgramBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineFutureType<String>(0, 'message');
      final program = host.bindCanonicalDefinitionsToHandles(component);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

      expect(
        () => program.invoke(6, <Object?>[handles.writable]),
        throwsStateError,
      );
      expect(host.table.contains(handles.writable), isTrue);

      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(
        program.invoke(2, <Object?>[handles.writable, 'returned']),
        isA<ComponentAsyncCopyResult>().having(
          (result) => result.status,
          'status',
          ComponentAsyncCopyStatus.dropped,
        ),
      );
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test(
      'resource scopes force-release fresh future writers after a drop trap',
      () async {
        final component = Component.decode(_canonicalFutureProgramBytes());
        expect(component.validate(), isEmpty);
        var dropCount = 0;
        final host = ComponentAsyncHost();
        host.defineFutureType<String>(
          0,
          'scoped-message',
          onDrop: () => dropCount++,
        );
        final program = host.bindCanonicalDefinitionsToHandles(component);

        await host.table.runScoped(() {
          final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

          expect(program.invoke(5, <Object?>[handles.readable]), isNull);
          expect(
            () => program.invoke(6, <Object?>[handles.writable]),
            throwsStateError,
          );
          expect(host.table.activeCount, 1);
        });

        expect(host.table.activeCount, 0);
        expect(dropCount, 1);
      },
    );

    test(
      'resource scopes detach leaked endpoint waitables after failures',
      () async {
        final component = Component.decode(_canonicalStreamProgramBytes());
        final host = ComponentAsyncHost();
        final waitableHost = ComponentWaitableHost(
          table: host.table,
          waitableResolvers: <ComponentWaitableResolver>[
            host.waitableForHandle,
          ],
        );
        host.defineStreamType<int>(0, 'scoped-stream');
        final program = host.bindCanonicalDefinitionsToHandles(component);
        late ComponentWaitable waitable;

        await expectLater(
          host.table.runScoped<void>(() {
            final set = waitableHost.waitableSetNew();
            final handles = _unpackHandles(
              program.invoke(0, const <Object?>[]),
            );
            waitableHost.waitableJoin(handles.readable, set);
            waitable = host.waitableForHandle(handles.readable)!;

            expect(waitable.inWaitableSet, isTrue);
            throw StateError('component failed');
          }),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'component failed',
            ),
          ),
        );

        expect(waitable.inWaitableSet, isFalse);
        expect(host.table.activeCount, 0);
      },
    );

    test(
      'resource scopes finish async value cleanup after discard errors',
      () async {
        final streamComponent = Component.decode(
          _canonicalStreamProgramBytes(),
        );
        final streamDiscarded = <int>[];
        var streamDrops = 0;
        final streamHost = ComponentAsyncHost();
        streamHost.defineStreamType<int>(
          0,
          'throwing-stream',
          onDrop: () => streamDrops++,
          onDiscard: (value) {
            streamDiscarded.add(value);
            throw StateError('stream discard failed');
          },
        );
        final streamProgram = streamHost.bindCanonicalDefinitionsToHandles(
          streamComponent,
        );

        await expectLater(
          streamHost.table.runScoped(() {
            final handles = _unpackHandles(
              streamProgram.invoke(0, const <Object?>[]),
            );
            expect(
              streamProgram.invoke(2, <Object?>[
                handles.writable,
                <int>[1, 2],
              ]),
              2,
            );
          }),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'stream discard failed',
            ),
          ),
        );
        expect(streamDiscarded, <int>[1, 2]);
        expect(streamDrops, 1);
        expect(streamHost.table.activeCount, 0);

        final futureComponent = Component.decode(
          _canonicalFutureProgramBytes(),
        );
        final futureDiscarded = <String>[];
        var futureDrops = 0;
        final futureHost = ComponentAsyncHost();
        futureHost.defineFutureType<String>(
          0,
          'throwing-future',
          onDrop: () => futureDrops++,
          onDiscard: (value) {
            futureDiscarded.add(value);
            throw StateError('future discard failed');
          },
        );
        final futureProgram = futureHost.bindCanonicalDefinitionsToHandles(
          futureComponent,
        );

        await expectLater(
          futureHost.table.runScoped(() {
            final handles = _unpackHandles(
              futureProgram.invoke(0, const <Object?>[]),
            );
            expect(
              futureProgram.invoke(2, <Object?>[handles.writable, 'owned']),
              isA<ComponentAsyncCopyResult>(),
            );
          }),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'future discard failed',
            ),
          ),
        );
        expect(futureDiscarded, <String>['owned']);
        expect(futureDrops, 1);
        expect(futureHost.table.activeCount, 0);
      },
    );

    test('binds decoded unit future definitions as a program', () {
      final component = Component.decode(_canonicalFutureProgramBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<Object?>(component, 0, 'ready');
      final program = host.bindCanonicalDefinitions(component);
      final future =
          program.invoke(0, const <Object?>[])! as ComponentFuture<Object?>;

      expect(
        program.invoke(2, <Object?>[future.writable, null]),
        isA<ComponentAsyncCopyResult>().having(
          (result) => result.status,
          'status',
          ComponentAsyncCopyStatus.completed,
        ),
      );
      expect(program.invoke(1, <Object?>[future.readable]), isNull);

      final rejected =
          program.invoke(0, const <Object?>[])! as ComponentFuture<Object?>;
      expect(
        () => program.invoke(2, <Object?>[rejected.writable, 'payload']),
        throwsStateError,
      );
    });

    test('rejects non-async definitions and mismatched type bindings', () {
      final component = Component.decode(_canonicalStreamProgramBytes());
      final host = ComponentAsyncHost();

      expect(
        () => host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.resourceNew,
            typeIndex: 0,
          ),
        ),
        throwsUnsupportedError,
      );
      expect(
        () =>
            host.bindCanonicalDefinition(component.canonicalDefinitions.first),
        throwsStateError,
      );

      host.defineFutureType<String>(0, 'wrong-kind');

      expect(
        () =>
            host.bindCanonicalDefinition(component.canonicalDefinitions.first),
        throwsStateError,
      );
    });

    test('validates host value and endpoint types', () {
      final component = Component.decode(_canonicalStreamProgramBytes());
      final host = ComponentAsyncHost();
      host.defineStreamType<int>(0, 'numbers');
      final program = host.bindCanonicalDefinitions(component);
      final stream =
          program.invoke(0, const <Object?>[])! as ComponentStream<int>;

      expect(
        () => program.invoke(2, <Object?>[
          stream.writable,
          <Object?>[1, 'bad'],
        ]),
        throwsStateError,
      );
      expect(
        () => program.invoke(1, <Object?>[stream.writable, 1]),
        throwsStateError,
      );
      expect(
        () => host.defineFutureTypeFromComponent<String>(component, 0, 'wrong'),
        throwsStateError,
      );
    });

    test('validates decoded stream element primitive values', () {
      final component = Component.decode(_streamStringTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<Object>(component, 0, 'strings');
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 0,
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
        ),
      );
      final stream = newOperation.streamNew() as ComponentStream<Object>;

      expect(
        writeOperation.streamWrite(stream.writable, <Object>['hello', 'wasi']),
        2,
      );
      expect(
        () => writeOperation.streamWrite(stream.writable, <Object>['ok', 3]),
        throwsStateError,
      );
    });

    test('copies decoded primitive stream values through canonical memory', () {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 1, Endian.little);
      data.setUint32(36, 0xffffffff, Endian.little);
      data.setUint32(40, 13, Endian.little);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 0,
        ),
      );
      final readOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final stream = newOperation.streamNew() as ComponentStream<int>;

      final writeResult = writeOperation.streamWriteFromMemory(
        stream.writable,
        memory,
        32,
        3,
      );
      final readResult = readOperation.streamReadToMemory(
        stream.readable,
        memory,
        96,
        2,
      );

      expect(writeResult.status, ComponentAsyncCopyStatus.completed);
      expect(writeResult.copiedElements, 3);
      expect(writeResult.packedResult, 3 << 4);
      expect(readResult.status, ComponentAsyncCopyStatus.completed);
      expect(readResult.copiedElements, 2);
      expect(data.getUint32(96, Endian.little), 1);
      expect(data.getUint32(100, Endian.little), 0xffffffff);
      expect(readOperation.streamRead(stream.readable, 2), <int>[13]);
    });

    test('copies handle-backed primitive stream values through memory', () {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 21, Endian.little);
      data.setUint32(36, 34, Endian.little);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 0,
        ),
      );
      final readOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final dropReadableOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropReadable,
          typeIndex: 0,
        ),
      );
      final dropWritableOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropWritable,
          typeIndex: 0,
        ),
      );
      final handles = newOperation.streamNewHandles();

      final writeResult = writeOperation.streamWriteHandleFromMemory(
        handles.writable,
        memory,
        32,
        2,
      );
      final readResult = readOperation.streamReadHandleToMemory(
        handles.readable,
        memory,
        96,
        2,
      );

      expect(writeResult.packedResult, 2 << 4);
      expect(readResult.packedResult, 2 << 4);
      expect(data.getUint32(96, Endian.little), 21);
      expect(data.getUint32(100, Endian.little), 34);
      expect(host.table.activeCount, 2);
      dropReadableOperation.streamDropReadableHandle(handles.readable);
      dropWritableOperation.streamDropWritableHandle(handles.writable);
      expect(host.table.activeCount, 0);
    });

    test('copies error-context stream handles through memory', () {
      final component = Component.decode(
        _streamErrorContextTypeComponentBytes(),
      );
      expect(component.validate(), isEmpty);
      final errorHost = ComponentErrorContextHost();
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      final errorHandle = errorHost.create('stream failed');
      data.setUint32(32, errorHandle, Endian.little);
      final host = ComponentAsyncHost(table: errorHost.table);
      host.defineStreamTypeFromComponent<int>(
        component,
        0,
        'error-context-stream',
      );
      final program = _streamErrorContextMemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 1]),
        1 << 4,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 96, 1]),
        1 << 4,
      );
      expect(data.getUint32(96, Endian.little), errorHandle);
      expect(errorHost.debugMessage(errorHandle), 'stream failed');
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(errorHost.table.activeCount, 1);
      errorHost.drop(errorHandle);
      expect(errorHost.table.activeCount, 0);
    });

    test('copies owned resource stream handles through canonical memory', () {
      final component = Component.decode(
        component_fixtures.streamOwnResourceTypeComponentBytes(),
      );
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 0x7fffffff, Endian.little);
      data.setUint32(36, 0x80000000, Endian.little);
      final host = ComponentAsyncHost();
      final bindings = host.componentAsyncValueBindings(component);

      expect(bindings.single.componentTypeIndex, 2);
      expect(bindings.single.memoryLayout!.byteLength, 4);
      expect(bindings.single.memoryLayout!.alignment, 4);

      host.defineStreamTypeFromComponent<int>(
        component,
        2,
        'owned-resource-stream',
      );
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 2,
        ),
      );
      final readOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 2,
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 2,
        ),
      );
      final dropReadableOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropReadable,
          typeIndex: 2,
        ),
      );
      final dropWritableOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropWritable,
          typeIndex: 2,
        ),
      );
      final handles = newOperation.streamNewHandles();

      final writeResult = writeOperation.streamWriteHandleFromMemory(
        handles.writable,
        memory,
        32,
        2,
      );
      final readResult = readOperation.streamReadHandleToMemory(
        handles.readable,
        memory,
        96,
        2,
      );

      expect(writeResult.packedResult, 2 << 4);
      expect(readResult.packedResult, 2 << 4);
      expect(data.getUint32(96, Endian.little), 0x7fffffff);
      expect(data.getUint32(100, Endian.little), 0x80000000);
      expect(host.table.activeCount, 2);
      dropReadableOperation.streamDropReadableHandle(handles.readable);
      dropWritableOperation.streamDropWritableHandle(handles.writable);
      expect(host.table.activeCount, 0);
    });

    test('invokes handle-backed stream memory copies with core ABI args', () {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 55, Endian.little);
      data.setUint32(36, 89, Endian.little);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final program = _streamU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 2]),
        2 << 4,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 96, 2]),
        2 << 4,
      );
      expect(data.getUint32(96, Endian.little), 55);
      expect(data.getUint32(100, Endian.little), 89);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('awaits pending handle-backed stream reads into memory', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 144, Endian.little);
      data.setUint32(36, 233, Endian.little);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final program = _streamU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      var completed = false;

      final pending =
          program.invokeWithMemoryAsync(2, memory, <Object?>[
            handles.readable,
            96,
            2,
          ])..then((_) {
            completed = true;
          });
      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 2]),
        2 << 4,
      );
      await expectLater(pending, completion(2 << 4));
      expect(completed, isTrue);
      expect(data.getUint32(96, Endian.little), 144);
      expect(data.getUint32(100, Endian.little), 233);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('publishes handle-backed stream read memory events', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 144, Endian.little);
      data.setUint32(36, 233, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final program = _streamU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);
      var completed = false;

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
          2,
        ]),
        componentAsyncBlocked,
      );
      final pending =
          waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128)
            ..then((_) {
              completed = true;
            });
      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);
      expect(
        () => program.invoke(3, <Object?>[handles.readable]),
        throwsStateError,
      );
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 2]),
        2 << 4,
      );

      await expectLater(pending, completion(2));
      expect(completed, isTrue);
      expect(data.getUint32(96, Endian.little), 144);
      expect(data.getUint32(100, Endian.little), 233);
      expect(data.getUint32(128, Endian.little), handles.readable);
      expect(data.getUint32(132, Endian.little), 2 << 4);
      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('rejects invalid stream read buffers before starting copies', () {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final invalidPointer = memory.buffer.lengthInBytes;
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final program = _streamU32MemoryHandleProgram(host);
      final newOperation = program.operations[0];
      final readOperation = program.operations[2];
      final stream = newOperation.streamNew() as ComponentStream<int>;

      expect(
        () => readOperation.streamReadToMemory(
          stream.readable,
          memory,
          invalidPointer,
          1,
        ),
        throwsRangeError,
      );
      stream.readable.drop();
      stream.writable.drop();

      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitable = host.waitableForHandle(handles.readable)!;
      expect(
        () => readOperation.streamReadHandleToMemory(
          handles.readable,
          memory,
          invalidPointer,
          1,
        ),
        throwsRangeError,
      );
      expect(
        () => readOperation.streamReadHandleToMemoryWhenAvailable(
          handles.readable,
          memory,
          invalidPointer,
          1,
        ),
        throwsRangeError,
      );
      expect(
        () => program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          invalidPointer,
          1,
        ]),
        throwsRangeError,
      );
      expect(waitable.hasActiveCopy, isFalse);
      expect(waitable.hasPendingEvent, isFalse);

      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('rejects invalid future read buffers before starting copies', () {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final invalidPointer = memory.buffer.lengthInBytes;
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryHandleProgram(host);
      final newOperation = program.operations[0];
      final readOperation = program.operations[2];
      final future = newOperation.futureNew() as ComponentFuture<int>;

      expect(
        () => readOperation.futureReadToMemory(
          future.readable,
          memory,
          invalidPointer,
        ),
        throwsRangeError,
      );
      future.readable.dispose();
      future.writable.dispose();

      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitable = host.waitableForHandle(handles.readable)!;
      expect(
        () => readOperation.futureReadHandleToMemory(
          handles.readable,
          memory,
          invalidPointer,
        ),
        throwsRangeError,
      );
      expect(
        () => readOperation.futureReadHandleToMemoryWhenReady(
          handles.readable,
          memory,
          invalidPointer,
        ),
        throwsRangeError,
      );
      expect(
        () => program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          invalidPointer,
        ]),
        throwsRangeError,
      );
      expect(waitable.hasActiveCopy, isFalse);
      expect(waitable.hasPendingEvent, isFalse);

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 0]),
        0,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 4]),
        0,
      );
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('delivers unexpected async copy failures as wait traps', () async {
      final component = Component.decode(_streamStringTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineStreamTypeFromComponent<Object>(component, 0, 'strings');
      final program = _streamStringMemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitable = host.waitableForHandle(handles.readable)!;
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);
      final failure = StateError('realloc failed');

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          32,
          1,
        ], realloc: (_, _, _, _) => throw failure),
        componentAsyncBlocked,
      );
      final pending = waitableHost.waitableSetWaitToMemory(
        waitableSet,
        memory,
        128,
      );
      expect(
        program.invoke(1, <Object?>[
          handles.writable,
          ['go'],
        ]),
        1,
      );

      await expectLater(pending, throwsA(same(failure)));
      expect(waitable.hasActiveCopy, isFalse);
      expect(waitable.hasPendingEvent, isFalse);

      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('rejects duplicate handle-backed stream read memory events', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 377, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final program = _streamU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
          1,
        ]),
        componentAsyncBlocked,
      );
      expect(
        () => program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          100,
          1,
        ]),
        throwsStateError,
      );
      expect(
        () => program.invoke(3, <Object?>[handles.readable]),
        throwsStateError,
      );

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 1]),
        1 << 4,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        () => program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          100,
          1,
        ]),
        throwsStateError,
      );
      expect(
        () => program.invoke(3, <Object?>[handles.readable]),
        throwsStateError,
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(2),
      );
      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test(
      'publishes cancelled handle-backed stream read memory events',
      () async {
        final component = Component.decode(_streamU32TypeComponentBytes());
        expect(component.validate(), isEmpty);
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final data = ByteData.view(memory.buffer);
        final host = ComponentAsyncHost();
        final waitableHost = ComponentWaitableHost(
          table: host.table,
          waitableResolvers: [host.waitableForHandle],
        );
        host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
        final program = _streamU32MemoryCancelHandleProgram(host);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        final waitableSet = waitableHost.waitableSetNew();
        waitableHost.waitableJoin(handles.readable, waitableSet);

        expect(
          program.invokeWithMemoryEvent(2, memory, <Object?>[
            handles.readable,
            96,
            1,
          ]),
          componentAsyncBlocked,
        );
        expect(
          program.invoke(3, <Object?>[handles.readable]),
          componentAsyncBlocked,
        );
        expect(
          () => program.invoke(3, <Object?>[handles.readable]),
          throwsStateError,
        );

        await expectLater(
          waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
          completion(2),
        );
        expect(data.getUint32(128, Endian.little), handles.readable);
        expect(
          data.getUint32(132, Endian.little),
          ComponentAsyncCopyResult.cancelled().packedResult,
        );
        waitableHost.waitableJoin(handles.readable, 0);
        waitableHost.waitableSetDrop(waitableSet);
        expect(program.invoke(5, <Object?>[handles.readable]), isNull);
        expect(program.invoke(6, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('keeps stream reads reusable after cancelling a copy', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 377, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final program = _streamU32MemoryCancelHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
          1,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invoke(3, <Object?>[handles.readable]),
        componentAsyncBlocked,
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(2),
      );

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
          1,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 1]),
        1 << 4,
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(2),
      );
      expect(data.getUint32(96, Endian.little), 377);
      expect(
        data.getUint32(132, Endian.little),
        ComponentAsyncCopyResult.completed(1).packedResult,
      );

      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test(
      'waits for synchronous handle-backed stream read cancel memory events',
      () async {
        final component = Component.decode(_streamU32TypeComponentBytes());
        expect(component.validate(), isEmpty);
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final host = ComponentAsyncHost();
        host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
        final program = _streamU32MemoryCancelHandleProgram(
          host,
          cancelIsAsync: false,
        );
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

        expect(
          program.invokeWithMemoryEvent(2, memory, <Object?>[
            handles.readable,
            96,
            1,
          ]),
          componentAsyncBlocked,
        );
        await expectLater(
          program.invokeAsync(3, <Object?>[handles.readable]),
          completion(ComponentAsyncCopyResult.cancelled().packedResult),
        );
        expect(
          () => program.invoke(3, <Object?>[handles.readable]),
          throwsStateError,
        );

        expect(program.invoke(5, <Object?>[handles.readable]), isNull);
        expect(program.invoke(6, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('publishes dropped handle-backed stream read memory events', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final program = _streamU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
          1,
        ]),
        componentAsyncBlocked,
      );
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);

      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(2),
      );
      expect(data.getUint32(128, Endian.little), handles.readable);
      expect(
        data.getUint32(132, Endian.little),
        ComponentAsyncCopyStatus.dropped.code,
      );
      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('returns dropped when a stream read starts after EOF', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<int>(component, 0, 'u32-stream');
      final program = _streamU32MemoryHandleProgram(host);

      ComponentAsyncEndpointHandles newClosedStream() {
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        expect(program.invoke(4, <Object?>[handles.writable]), isNull);
        return handles;
      }

      final direct = newClosedStream();
      expect(
        program.invokeWithMemory(2, memory, <Object?>[direct.readable, 96, 1]),
        ComponentAsyncCopyResult.dropped().packedResult,
      );
      expect(program.invoke(3, <Object?>[direct.readable]), isNull);

      final event = newClosedStream();
      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          event.readable,
          96,
          1,
        ]),
        ComponentAsyncCopyResult.dropped().packedResult,
      );
      expect(program.invoke(3, <Object?>[event.readable]), isNull);

      final awaited = newClosedStream();
      await expectLater(
        program.invokeWithMemoryAsync(2, memory, <Object?>[
          awaited.readable,
          96,
          1,
        ]),
        completion(ComponentAsyncCopyResult.dropped().packedResult),
      );
      expect(program.invoke(3, <Object?>[awaited.readable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('cancels bounded handle-backed stream write memory events', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 3, Endian.little);
      data.setUint32(36, 5, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineStreamTypeFromComponent<int>(
        component,
        0,
        'u32-stream',
        maxBufferedElements: 1,
      );
      final program = _streamU32MemoryCancelHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.writable, waitableSet);

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 1]),
        1 << 4,
      );
      expect(
        program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          36,
          1,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invoke(4, <Object?>[handles.writable]),
        componentAsyncBlocked,
      );

      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(3),
      );
      expect(data.getUint32(128, Endian.little), handles.writable);
      expect(
        data.getUint32(132, Endian.little),
        ComponentAsyncCopyResult.cancelled().packedResult,
      );
      waitableHost.waitableJoin(handles.writable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('keeps stream writes reusable after cancelling a copy', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 610, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineStreamTypeFromComponent<int>(
        component,
        0,
        'u32-stream',
        maxBufferedElements: 0,
      );
      final program = _streamU32MemoryCancelHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.writable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          32,
          1,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invoke(4, <Object?>[handles.writable]),
        componentAsyncBlocked,
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(3),
      );

      expect(
        program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          32,
          1,
        ]),
        componentAsyncBlocked,
      );
      await expectLater(
        program.invokeWithMemoryAsync(2, memory, <Object?>[
          handles.readable,
          96,
          1,
        ]),
        completion(ComponentAsyncCopyResult.completed(1).packedResult),
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(3),
      );
      expect(data.getUint32(96, Endian.little), 610);
      expect(
        data.getUint32(132, Endian.little),
        ComponentAsyncCopyResult.completed(1).packedResult,
      );

      waitableHost.waitableJoin(handles.writable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test(
      'waits for synchronous bounded stream write cancel memory events',
      () async {
        final component = Component.decode(_streamU32TypeComponentBytes());
        expect(component.validate(), isEmpty);
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final data = ByteData.view(memory.buffer);
        data.setUint32(32, 3, Endian.little);
        data.setUint32(36, 5, Endian.little);
        final host = ComponentAsyncHost();
        host.defineStreamTypeFromComponent<int>(
          component,
          0,
          'u32-stream',
          maxBufferedElements: 1,
        );
        final program = _streamU32MemoryCancelHandleProgram(
          host,
          cancelIsAsync: false,
        );
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

        expect(
          program.invokeWithMemory(1, memory, <Object?>[
            handles.writable,
            32,
            1,
          ]),
          1 << 4,
        );
        expect(
          program.invokeWithMemoryEvent(1, memory, <Object?>[
            handles.writable,
            36,
            1,
          ]),
          componentAsyncBlocked,
        );
        await expectLater(
          program.invokeAsync(4, <Object?>[handles.writable]),
          completion(ComponentAsyncCopyResult.cancelled().packedResult),
        );

        expect(program.invoke(5, <Object?>[handles.readable]), isNull);
        expect(program.invoke(6, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test(
      'publishes dropped bounded handle-backed stream write memory events',
      () async {
        final component = Component.decode(_streamU32TypeComponentBytes());
        expect(component.validate(), isEmpty);
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final data = ByteData.view(memory.buffer);
        data.setUint32(32, 3, Endian.little);
        data.setUint32(36, 5, Endian.little);
        final host = ComponentAsyncHost();
        final waitableHost = ComponentWaitableHost(
          table: host.table,
          waitableResolvers: [host.waitableForHandle],
        );
        host.defineStreamTypeFromComponent<int>(
          component,
          0,
          'u32-stream',
          maxBufferedElements: 1,
        );
        final program = _streamU32MemoryHandleProgram(host);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        final waitableSet = waitableHost.waitableSetNew();
        waitableHost.waitableJoin(handles.writable, waitableSet);

        expect(
          program.invokeWithMemory(1, memory, <Object?>[
            handles.writable,
            32,
            1,
          ]),
          1 << 4,
        );
        expect(
          program.invokeWithMemoryEvent(1, memory, <Object?>[
            handles.writable,
            36,
            1,
          ]),
          componentAsyncBlocked,
        );
        expect(program.invoke(3, <Object?>[handles.readable]), isNull);

        await expectLater(
          waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
          completion(3),
        );
        expect(data.getUint32(128, Endian.little), handles.writable);
        expect(
          data.getUint32(132, Endian.little),
          ComponentAsyncCopyStatus.dropped.code,
        );
        waitableHost.waitableJoin(handles.writable, 0);
        waitableHost.waitableSetDrop(waitableSet);
        expect(program.invoke(4, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test(
      'publishes dropped when a stream write starts after reader drop',
      () async {
        final component = Component.decode(_streamU32TypeComponentBytes());
        expect(component.validate(), isEmpty);
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final data = ByteData.view(memory.buffer);
        data.setUint32(32, 3, Endian.little);
        final host = ComponentAsyncHost();
        final waitableHost = ComponentWaitableHost(
          table: host.table,
          waitableResolvers: [host.waitableForHandle],
        );
        host.defineStreamTypeFromComponent<int>(
          component,
          0,
          'u32-stream',
          maxBufferedElements: 0,
        );
        final program = _streamU32MemoryHandleProgram(host);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        final waitableSet = waitableHost.waitableSetNew();
        waitableHost.waitableJoin(handles.writable, waitableSet);

        expect(program.invoke(3, <Object?>[handles.readable]), isNull);
        expect(
          program.invokeWithMemoryEvent(1, memory, <Object?>[
            handles.writable,
            32,
            1,
          ]),
          componentAsyncBlocked,
        );
        await expectLater(
          waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
          completion(3),
        );
        expect(data.getUint32(128, Endian.little), handles.writable);
        expect(
          data.getUint32(132, Endian.little),
          ComponentAsyncCopyStatus.dropped.code,
        );

        waitableHost.waitableJoin(handles.writable, 0);
        waitableHost.waitableSetDrop(waitableSet);
        expect(program.invoke(4, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test(
      'publishes bounded handle-backed stream write memory events',
      () async {
        final component = Component.decode(_streamU32TypeComponentBytes());
        expect(component.validate(), isEmpty);
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final data = ByteData.view(memory.buffer);
        data.setUint32(32, 3, Endian.little);
        data.setUint32(36, 5, Endian.little);
        final host = ComponentAsyncHost();
        final waitableHost = ComponentWaitableHost(
          table: host.table,
          waitableResolvers: [host.waitableForHandle],
        );
        host.defineStreamTypeFromComponent<int>(
          component,
          0,
          'u32-stream',
          maxBufferedElements: 1,
        );
        final program = _streamU32MemoryHandleProgram(host);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        final waitableSet = waitableHost.waitableSetNew();
        waitableHost.waitableJoin(handles.writable, waitableSet);

        expect(
          program.invokeWithMemory(1, memory, <Object?>[
            handles.writable,
            32,
            1,
          ]),
          1 << 4,
        );
        expect(
          program.invokeWithMemoryEvent(1, memory, <Object?>[
            handles.writable,
            36,
            1,
          ]),
          componentAsyncBlocked,
        );
        expect(
          program.invokeWithMemory(2, memory, <Object?>[
            handles.readable,
            96,
            1,
          ]),
          1 << 4,
        );

        await expectLater(
          waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
          completion(3),
        );
        expect(data.getUint32(128, Endian.little), handles.writable);
        expect(data.getUint32(132, Endian.little), 1 << 4);
        expect(
          program.invokeWithMemory(2, memory, <Object?>[
            handles.readable,
            100,
            1,
          ]),
          1 << 4,
        );
        expect(data.getUint32(96, Endian.little), 3);
        expect(data.getUint32(100, Endian.little), 5);
        waitableHost.waitableJoin(handles.writable, 0);
        waitableHost.waitableSetDrop(waitableSet);
        expect(program.invoke(3, <Object?>[handles.readable]), isNull);
        expect(program.invoke(4, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('awaits bounded handle-backed stream writes from memory', () async {
      final component = Component.decode(_streamU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 3, Endian.little);
      data.setUint32(36, 5, Endian.little);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<int>(
        component,
        0,
        'u32-stream',
        maxBufferedElements: 1,
      );
      final program = _streamU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 1]),
        1 << 4,
      );
      var completed = false;

      final pending =
          program.invokeWithMemoryAsync(1, memory, <Object?>[
            handles.writable,
            36,
            1,
          ])..then((_) {
            completed = true;
          });
      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 96, 1]),
        1 << 4,
      );
      await expectLater(pending, completion(1 << 4));
      expect(completed, isTrue);
      expect(
        program.invokeWithMemory(2, memory, <Object?>[
          handles.readable,
          100,
          1,
        ]),
        1 << 4,
      );
      expect(data.getUint32(96, Endian.little), 3);
      expect(data.getUint32(100, Endian.little), 5);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('copies decoded string stream values from canonical memory', () {
      final stringComponent = Component.decode(
        _streamStringTypeComponentBytes(),
      );
      expect(stringComponent.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<Object>(stringComponent, 0, 'strings');
      final stringWrite = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.stringEncodingUtf16,
            ),
          ],
        ),
      );
      final stringStream = ComponentStream<Object>('strings');
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint16(96, 0x68, Endian.little);
      data.setUint16(98, 0xe9, Endian.little);
      data.setUint32(32, 96, Endian.little);
      data.setUint32(36, 2, Endian.little);

      final result = stringWrite.streamWriteFromMemory(
        stringStream.writable,
        memory,
        32,
        1,
      );

      expect(result.packedResult, 1 << 4);
      expect(stringStream.readable.read(1), ['hé']);
    });

    test('rejects out-of-bounds string stream record ranges', () {
      final stringComponent = Component.decode(
        _streamStringTypeComponentBytes(),
      );
      expect(stringComponent.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<Object>(stringComponent, 0, 'strings');
      final stringWrite = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final stringStream = ComponentStream<Object>('strings');
      final memory = Memory(const MemoryDescriptor(initial: 1));

      expect(
        () => stringWrite.streamWriteFromMemory(
          stringStream.writable,
          memory,
          0,
          memory.buffer.lengthInBytes ~/ 8 + 1,
        ),
        throwsRangeError,
      );
      expect(stringStream.readable.read(1), isEmpty);
    });

    test('writes decoded string stream reads to canonical memory', () {
      final component = Component.decode(_streamStringTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<Object>(component, 0, 'strings');
      final program = _streamStringMemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      var nextPointer = 96;

      expect(
        program.invoke(1, <Object?>[
          handles.writable,
          ['hé'],
        ]),
        1,
      );
      expect(
        program.invokeWithMemory(
          2,
          memory,
          <Object?>[handles.readable, 32, 1],
          realloc: (oldPointer, oldSize, alignment, newSize) {
            expect(oldPointer, 0);
            expect(oldSize, 0);
            expect(alignment, 2);
            expect(newSize, 4);
            final pointer = nextPointer;
            nextPointer += newSize;
            return pointer;
          },
        ),
        1 << 4,
      );
      expect(data.getUint32(32, Endian.little), 96);
      expect(data.getUint32(36, Endian.little), 2);
      expect(data.getUint16(96, Endian.little), 0x68);
      expect(data.getUint16(98, Endian.little), 0xe9);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('copies decoded list stream values through canonical memory', () {
      final component = Component.decode(_streamListU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<ComponentValueData>(
        component,
        1,
        'u32-lists',
      );
      final program = _streamListU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 96, Endian.little);
      data.setUint32(36, 2, Endian.little);
      data.setUint32(96, 7, Endian.little);
      data.setUint32(100, 8, Endian.little);

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 1]),
        1 << 4,
      );
      expect(
        () => program.invokeWithMemory(2, memory, <Object?>[
          handles.readable,
          64,
          1,
        ]),
        throwsUnsupportedError,
      );
      expect(
        program.invokeWithMemory(
          2,
          memory,
          <Object?>[handles.readable, 64, 1],
          realloc: (oldPointer, oldSize, alignment, newSize) {
            expect(oldPointer, 0);
            expect(oldSize, 0);
            expect(alignment, 4);
            expect(newSize, 8);
            return 128;
          },
        ),
        1 << 4,
      );
      expect(data.getUint32(64, Endian.little), 128);
      expect(data.getUint32(68, Endian.little), 2);
      expect(data.getUint32(128, Endian.little), 7);
      expect(data.getUint32(132, Endian.little), 8);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test(
      'copies decoded string list stream values through canonical memory',
      () {
        final component = Component.decode(
          _streamListStringTypeComponentBytes(),
        );
        expect(component.validate(), isEmpty);
        final host = ComponentAsyncHost();
        host.defineStreamTypeFromComponent<ComponentValueData>(
          component,
          1,
          'string-lists',
        );
        final program = _streamListStringMemoryHandleProgram(host);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final bytes = Uint8List.view(memory.buffer);
        final data = ByteData.view(memory.buffer);
        bytes.setAll(160, 'go'.codeUnits);
        bytes.setAll(176, 'hi'.codeUnits);
        data.setUint32(96, 160, Endian.little);
        data.setUint32(100, 2, Endian.little);
        data.setUint32(104, 176, Endian.little);
        data.setUint32(108, 2, Endian.little);
        data.setUint32(32, 96, Endian.little);
        data.setUint32(36, 2, Endian.little);

        expect(
          program.invokeWithMemory(1, memory, <Object?>[
            handles.writable,
            32,
            1,
          ]),
          1 << 4,
        );
        final allocations = <int>[224, 256, 272];
        expect(
          program.invokeWithMemory(
            2,
            memory,
            <Object?>[handles.readable, 64, 1],
            realloc: (oldPointer, oldSize, alignment, newSize) {
              expect(oldPointer, 0);
              expect(oldSize, 0);
              if (allocations.length == 3) {
                expect(alignment, 4);
                expect(newSize, 16);
              } else {
                expect(alignment, 1);
                expect(newSize, 2);
              }
              return allocations.removeAt(0);
            },
          ),
          1 << 4,
        );
        expect(data.getUint32(64, Endian.little), 224);
        expect(data.getUint32(68, Endian.little), 2);
        expect(data.getUint32(224, Endian.little), 256);
        expect(data.getUint32(228, Endian.little), 2);
        expect(data.getUint32(232, Endian.little), 272);
        expect(data.getUint32(236, Endian.little), 2);
        expect(String.fromCharCodes(bytes.sublist(256, 258)), 'go');
        expect(String.fromCharCodes(bytes.sublist(272, 274)), 'hi');
        expect(allocations, isEmpty);
        expect(program.invoke(3, <Object?>[handles.readable]), isNull);
        expect(program.invoke(4, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('copies decoded flags stream values through canonical memory', () {
      final component = Component.decode(_streamFlagsTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<ComponentValueData>(
        component,
        1,
        'flags',
      );
      final program = _streamFlagsMemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint8(32, 0x05);

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 1]),
        1 << 4,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 64, 1]),
        1 << 4,
      );
      expect(data.getUint8(64), 0x05);

      final duplicate = ComponentValueData(
        kind: ComponentValueDataKind.flags,
        rawBytes: Uint8List(0),
        labels: ['a', 'a'],
      );
      expect(
        () => program.invoke(1, <Object?>[
          handles.writable,
          [duplicate],
        ]),
        throwsStateError,
      );
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('rejects conflicting option stream value selectors', () {
      final component = Component.decode(_streamOptionU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<ComponentValueData>(
        component,
        1,
        'options',
      );
      final program = _streamOptionU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint8(32, 1);
      data.setUint32(36, 0x12345678, Endian.little);

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32, 1]),
        1 << 4,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 64, 1]),
        1 << 4,
      );
      expect(data.getUint8(64), 1);
      expect(data.getUint32(68, Endian.little), 0x12345678);

      final conflicting = ComponentValueData(
        kind: ComponentValueDataKind.option,
        rawBytes: Uint8List(0),
        index: 1,
        isSome: false,
        associatedValue: ComponentValueData(
          kind: ComponentValueDataKind.integer,
          rawBytes: Uint8List(0),
          integer: 7,
        ),
      );
      expect(
        () => program.invoke(1, <Object?>[
          handles.writable,
          [conflicting],
        ]),
        throwsStateError,
      );
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('does not require realloc for empty string stream reads', () {
      final component = Component.decode(_streamStringTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<Object>(component, 0, 'strings');
      final program = _streamStringMemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));

      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 32, 0]),
        0,
      );
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('awaits pending string stream reads into canonical memory', () async {
      final component = Component.decode(_streamStringTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<Object>(component, 0, 'strings');
      final program = _streamStringMemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      var completed = false;

      final pending =
          program.invokeWithMemoryAsync(
            2,
            memory,
            <Object?>[handles.readable, 32, 1],
            realloc: (oldPointer, oldSize, alignment, newSize) {
              expect(oldPointer, 0);
              expect(oldSize, 0);
              expect(alignment, 2);
              expect(newSize, 4);
              return 96;
            },
          )..then((_) {
            completed = true;
          });
      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);
      expect(
        program.invoke(1, <Object?>[
          handles.writable,
          ['go'],
        ]),
        1,
      );
      await expectLater(pending, completion(1 << 4));
      expect(completed, isTrue);
      expect(data.getUint32(32, Endian.little), 96);
      expect(data.getUint32(36, Endian.little), 2);
      expect(data.getUint16(96, Endian.little), 0x67);
      expect(data.getUint16(98, Endian.little), 0x6f);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('rejects unaligned stream memory copies', () {
      final u32Component = Component.decode(_streamU32TypeComponentBytes());
      expect(u32Component.validate(), isEmpty);
      final numberHost = ComponentAsyncHost();
      numberHost.defineStreamTypeFromComponent<int>(
        u32Component,
        0,
        'u32-stream',
      );
      final u32Write = numberHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final numberStream = ComponentStream<int>('u32-stream');
      final memory = Memory(const MemoryDescriptor(initial: 1));

      expect(
        () => u32Write.streamWriteFromMemory(
          numberStream.writable,
          memory,
          33,
          1,
        ),
        throwsStateError,
      );
    });

    test('loads nonzero canonical bool stream memory values as true', () {
      final component = Component.decode(_streamBoolTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final bytes = Uint8List.view(memory.buffer);
      bytes[32] = 2;
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<bool>(component, 0, 'bool-stream');
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 0,
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final stream = newOperation.streamNew() as ComponentStream<bool>;

      expect(
        writeOperation
            .streamWriteFromMemory(stream.writable, memory, 32, 1)
            .packedResult,
        1 << 4,
      );
      expect(stream.readable.read(1), [true]);
    });

    test('validates decoded future element integer bounds', () {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureNew,
          typeIndex: 0,
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 0,
        ),
      );

      final accepted = newOperation.futureNew() as ComponentFuture<int>;
      writeOperation.futureWrite(accepted.writable, 0xffffffff);
      expect(accepted.readable.read(), 0xffffffff);

      final rejected = newOperation.futureNew() as ComponentFuture<int>;
      expect(
        () => writeOperation.futureWrite(rejected.writable, -1),
        throwsStateError,
      );
      expect(
        () => writeOperation.futureWrite(rejected.writable, 0x100000000),
        throwsStateError,
      );
    });

    test('copies decoded primitive future values through canonical memory', () {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 0xffffffff, Endian.little);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureNew,
          typeIndex: 0,
        ),
      );
      final readOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureRead,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final future = newOperation.futureNew() as ComponentFuture<int>;

      final writeResult = writeOperation.futureWriteFromMemory(
        future.writable,
        memory,
        32,
      );
      final readResult = readOperation.futureReadToMemory(
        future.readable,
        memory,
        96,
      );

      expect(writeResult.status, ComponentAsyncCopyStatus.completed);
      expect(writeResult.copiedElements, 0);
      expect(writeResult.packedResult, 0);
      expect(readResult.status, ComponentAsyncCopyStatus.completed);
      expect(readResult.copiedElements, 0);
      expect(readResult.packedResult, 0);
      expect(data.getUint32(96, Endian.little), 0xffffffff);
    });

    test('copies handle-backed primitive future values through memory', () {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 377, Endian.little);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureNew,
          typeIndex: 0,
        ),
      );
      final readOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureRead,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final dropReadableOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropReadable,
          typeIndex: 0,
        ),
      );
      final dropWritableOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropWritable,
          typeIndex: 0,
        ),
      );
      final handles = newOperation.futureNewHandles();

      final writeResult = writeOperation.futureWriteHandleFromMemory(
        handles.writable,
        memory,
        32,
      );
      final readResult = readOperation.futureReadHandleToMemory(
        handles.readable,
        memory,
        96,
      );

      expect(writeResult.packedResult, 0);
      expect(readResult.packedResult, 0);
      expect(data.getUint32(96, Endian.little), 377);
      expect(
        () => readOperation.futureReadHandleToMemory(
          handles.readable,
          memory,
          100,
        ),
        throwsStateError,
      );
      expect(host.table.activeCount, 2);
      dropReadableOperation.futureDropReadableHandle(handles.readable);
      dropWritableOperation.futureDropWritableHandle(handles.writable);
      expect(host.table.activeCount, 0);
    });

    test('copies error-context future handles through memory', () {
      final component = Component.decode(
        _futureErrorContextTypeComponentBytes(),
      );
      expect(component.validate(), isEmpty);
      final errorHost = ComponentErrorContextHost();
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      final errorHandle = errorHost.create('future failed');
      data.setUint32(32, errorHandle, Endian.little);
      final host = ComponentAsyncHost(table: errorHost.table);
      host.defineFutureTypeFromComponent<int>(
        component,
        0,
        'error-context-future',
      );
      final program = _futureErrorContextMemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        0,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 96]),
        0,
      );
      expect(data.getUint32(96, Endian.little), errorHandle);
      expect(errorHost.debugMessage(errorHandle), 'future failed');
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(errorHost.table.activeCount, 1);
      errorHost.drop(errorHandle);
      expect(errorHost.table.activeCount, 0);
    });

    test('invokes handle-backed future memory copies with core ABI args', () {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 987, Endian.little);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        0,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 96]),
        0,
      );
      expect(data.getUint32(96, Endian.little), 987);
      expect(
        () => program.invokeWithMemory(2, memory, <Object?>[
          handles.readable,
          100,
        ]),
        throwsStateError,
      );
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('copies owned resource future handles through canonical memory', () {
      final component = Component.decode(
        component_fixtures.futureOwnResourceTypeComponentBytes(),
      );
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 0xffffffff, Endian.little);
      final host = ComponentAsyncHost();
      final bindings = host.componentAsyncValueBindings(component);

      expect(bindings.single.componentTypeIndex, 2);
      expect(bindings.single.memoryLayout!.byteLength, 4);
      expect(bindings.single.memoryLayout!.alignment, 4);

      host.defineFutureTypeFromComponent<int>(
        component,
        2,
        'owned-resource-future',
      );
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureNew,
          typeIndex: 2,
        ),
      );
      final readOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureRead,
          typeIndex: 2,
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 2,
        ),
      );
      final dropReadableOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropReadable,
          typeIndex: 2,
        ),
      );
      final dropWritableOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropWritable,
          typeIndex: 2,
        ),
      );
      final handles = newOperation.futureNewHandles();

      expect(
        writeOperation
            .futureWriteHandleFromMemory(handles.writable, memory, 32)
            .packedResult,
        0,
      );
      expect(
        readOperation
            .futureReadHandleToMemory(handles.readable, memory, 96)
            .packedResult,
        0,
      );
      expect(data.getUint32(96, Endian.little), 0xffffffff);
      expect(host.table.activeCount, 2);
      dropReadableOperation.futureDropReadableHandle(handles.readable);
      dropWritableOperation.futureDropWritableHandle(handles.writable);
      expect(host.table.activeCount, 0);
    });

    test('awaits pending handle-backed future reads into memory', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 1597, Endian.little);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      var completed = false;

      final pending =
          program.invokeWithMemoryAsync(2, memory, <Object?>[
            handles.readable,
            96,
          ])..then((_) {
            completed = true;
          });
      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);
      await expectLater(
        program.invokeWithMemoryAsync(2, memory, <Object?>[
          handles.readable,
          100,
        ]),
        throwsStateError,
      );
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        0,
      );
      await expectLater(pending, completion(0));
      expect(completed, isTrue);
      expect(data.getUint32(96, Endian.little), 1597);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('publishes handle-backed future read memory events', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 1597, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        0,
      );

      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(4),
      );
      expect(data.getUint32(96, Endian.little), 1597);
      expect(data.getUint32(128, Endian.little), handles.readable);
      expect(data.getUint32(132, Endian.little), 0);
      expect(
        () => program.invokeWithMemory(2, memory, <Object?>[
          handles.readable,
          100,
        ]),
        throwsStateError,
      );
      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('publishes handle-backed future write memory events', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 610, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.writable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          32,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 96]),
        0,
      );
      await Future<void>.delayed(Duration.zero);
      expect(
        () => program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          32,
        ]),
        throwsStateError,
      );
      expect(
        () => program.invoke(4, <Object?>[handles.writable]),
        throwsStateError,
      );

      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(5),
      );
      expect(data.getUint32(96, Endian.little), 610);
      expect(data.getUint32(128, Endian.little), handles.writable);
      expect(data.getUint32(132, Endian.little), 0);
      waitableHost.waitableJoin(handles.writable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('cancels handle-backed future read memory events', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryCancelHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invoke(3, <Object?>[handles.readable]),
        componentAsyncBlocked,
      );
      expect(
        () => program.invoke(3, <Object?>[handles.readable]),
        throwsStateError,
      );
      expect(
        () => program.invoke(5, <Object?>[handles.readable]),
        throwsStateError,
      );

      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(4),
      );
      expect(data.getUint32(128, Endian.little), handles.readable);
      expect(
        data.getUint32(132, Endian.little),
        ComponentAsyncCopyResult.cancelled().packedResult,
      );
      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 0]),
        ComponentAsyncCopyResult.dropped().packedResult,
      );
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('keeps future reads reusable after cancelling a copy', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 610, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryCancelHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invoke(3, <Object?>[handles.readable]),
        componentAsyncBlocked,
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(4),
      );

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        ComponentAsyncCopyResult.completed(0).packedResult,
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(4),
      );
      expect(data.getUint32(96, Endian.little), 610);
      expect(
        data.getUint32(132, Endian.little),
        ComponentAsyncCopyResult.completed(0).packedResult,
      );

      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('waits for synchronous future read cancel memory events', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryCancelHandleProgram(
        host,
        cancelIsAsync: false,
      );
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
        ]),
        componentAsyncBlocked,
      );
      await expectLater(
        program.invokeAsync(3, <Object?>[handles.readable]),
        completion(ComponentAsyncCopyResult.cancelled().packedResult),
      );

      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 0]),
        ComponentAsyncCopyResult.dropped().packedResult,
      );
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('cancels handle-backed future write memory events', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 610, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryCancelHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.writable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          32,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invoke(4, <Object?>[handles.writable]),
        componentAsyncBlocked,
      );

      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(5),
      );
      expect(data.getUint32(128, Endian.little), handles.writable);
      expect(
        data.getUint32(132, Endian.little),
        ComponentAsyncCopyResult.cancelled().packedResult,
      );
      waitableHost.waitableJoin(handles.writable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        ComponentAsyncCopyResult.dropped().packedResult,
      );
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('keeps future writes reusable after cancelling a copy', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 610, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryCancelHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.writable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          32,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invoke(4, <Object?>[handles.writable]),
        componentAsyncBlocked,
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(5),
      );

      expect(
        program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          32,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 96]),
        ComponentAsyncCopyResult.completed(0).packedResult,
      );
      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(5),
      );
      expect(data.getUint32(96, Endian.little), 610);
      expect(
        data.getUint32(132, Endian.little),
        ComponentAsyncCopyResult.completed(0).packedResult,
      );

      waitableHost.waitableJoin(handles.writable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('waits for synchronous future write cancel memory events', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 610, Endian.little);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryCancelHandleProgram(
        host,
        cancelIsAsync: false,
      );
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));

      expect(
        program.invokeWithMemoryEvent(1, memory, <Object?>[
          handles.writable,
          32,
        ]),
        componentAsyncBlocked,
      );
      await expectLater(
        program.invokeAsync(4, <Object?>[handles.writable]),
        completion(ComponentAsyncCopyResult.cancelled().packedResult),
      );

      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        ComponentAsyncCopyResult.dropped().packedResult,
      );
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test(
      'publishes dropped handle-backed future write memory events',
      () async {
        final component = Component.decode(_futureU32TypeComponentBytes());
        expect(component.validate(), isEmpty);
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final data = ByteData.view(memory.buffer);
        data.setUint32(32, 610, Endian.little);
        final host = ComponentAsyncHost();
        final waitableHost = ComponentWaitableHost(
          table: host.table,
          waitableResolvers: [host.waitableForHandle],
        );
        host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
        final program = _futureU32MemoryHandleProgram(host);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        final waitableSet = waitableHost.waitableSetNew();
        waitableHost.waitableJoin(handles.writable, waitableSet);

        expect(
          program.invokeWithMemoryEvent(1, memory, <Object?>[
            handles.writable,
            32,
          ]),
          componentAsyncBlocked,
        );
        expect(program.invoke(3, <Object?>[handles.readable]), isNull);

        await expectLater(
          waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
          completion(5),
        );
        expect(data.getUint32(128, Endian.little), handles.writable);
        expect(
          data.getUint32(132, Endian.little),
          ComponentAsyncCopyStatus.dropped.code,
        );
        waitableHost.waitableJoin(handles.writable, 0);
        waitableHost.waitableSetDrop(waitableSet);
        expect(program.invoke(4, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('does not cancel completed future read memory events', () async {
      final component = Component.decode(_futureU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 987, Endian.little);
      final host = ComponentAsyncHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      host.defineFutureTypeFromComponent<int>(component, 0, 'u32-future');
      final program = _futureU32MemoryCancelHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final waitableSet = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handles.readable, waitableSet);

      expect(
        program.invokeWithMemoryEvent(2, memory, <Object?>[
          handles.readable,
          96,
        ]),
        componentAsyncBlocked,
      );
      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        0,
      );
      expect(
        program.invoke(3, <Object?>[handles.readable]),
        componentAsyncBlocked,
      );

      await expectLater(
        waitableHost.waitableSetWaitToMemory(waitableSet, memory, 128),
        completion(4),
      );
      expect(data.getUint32(96, Endian.little), 987);
      expect(data.getUint32(128, Endian.little), handles.readable);
      expect(data.getUint32(132, Endian.little), 0);
      waitableHost.waitableJoin(handles.readable, 0);
      waitableHost.waitableSetDrop(waitableSet);
      expect(program.invoke(5, <Object?>[handles.readable]), isNull);
      expect(program.invoke(6, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('copies decoded string future values from canonical memory', () {
      final stringComponent = Component.decode(
        _futureStringTypeComponentBytes(),
      );
      expect(stringComponent.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<Object>(stringComponent, 0, 'strings');
      final stringWrite = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final stringFuture = ComponentFuture<Object>('strings');
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final bytes = Uint8List.view(memory.buffer);
      final data = ByteData.view(memory.buffer);
      bytes.setAll(96, 'ready'.codeUnits);
      data.setUint32(32, 96, Endian.little);
      data.setUint32(36, 5, Endian.little);

      final result = stringWrite.futureWriteFromMemory(
        stringFuture.writable,
        memory,
        32,
      );

      expect(result.packedResult, 0);
      expect(stringFuture.readable.read(), 'ready');
    });

    test('writes decoded string future reads to canonical memory', () {
      final component = Component.decode(_futureStringTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<Object>(component, 0, 'strings');
      final program = _futureStringMemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final bytes = Uint8List.view(memory.buffer);

      program.invoke(1, <Object?>[handles.writable, 'done']);
      expect(
        program.invokeWithMemory(
          2,
          memory,
          <Object?>[handles.readable, 96],
          realloc: (oldPointer, oldSize, alignment, newSize) {
            expect(oldPointer, 0);
            expect(oldSize, 0);
            expect(alignment, 1);
            expect(newSize, 4);
            return 128;
          },
        ),
        0,
      );
      final data = ByteData.view(memory.buffer);
      expect(data.getUint32(96, Endian.little), 128);
      expect(data.getUint32(100, Endian.little), 4);
      expect(String.fromCharCodes(bytes.sublist(128, 132)), 'done');
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('rejects non-scalar char future values before memory copies', () {
      final component = Component.decode(_futureCharTypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<String>(component, 0, 'char-future');
      final program = _futureU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);

      expect(
        () => program.invoke(1, <Object?>[
          handles.writable,
          String.fromCharCode(0xd800),
        ]),
        throwsStateError,
      );

      expect(
        program.invoke(1, <Object?>[handles.writable, 'A']),
        isA<ComponentAsyncCopyResult>().having(
          (result) => result.status,
          'status',
          ComponentAsyncCopyStatus.completed,
        ),
      );
      expect(
        program.invokeWithMemory(2, memory, <Object?>[handles.readable, 64]),
        0,
      );
      expect(data.getUint32(64, Endian.little), 0x41);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('copies decoded list future values through canonical memory', () {
      final component = Component.decode(_futureListU32TypeComponentBytes());
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineFutureTypeFromComponent<ComponentValueData>(
        component,
        1,
        'u32-lists',
      );
      final program = _futureListU32MemoryHandleProgram(host);
      final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      data.setUint32(32, 96, Endian.little);
      data.setUint32(36, 2, Endian.little);
      data.setUint32(96, 7, Endian.little);
      data.setUint32(100, 8, Endian.little);

      expect(
        program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
        0,
      );
      expect(
        () => program.invokeWithMemory(2, memory, <Object?>[
          handles.readable,
          64,
        ]),
        throwsUnsupportedError,
      );
      expect(
        program.invokeWithMemory(
          2,
          memory,
          <Object?>[handles.readable, 64],
          realloc: (oldPointer, oldSize, alignment, newSize) {
            expect(oldPointer, 0);
            expect(oldSize, 0);
            expect(alignment, 4);
            expect(newSize, 8);
            return 128;
          },
        ),
        0,
      );
      expect(data.getUint32(64, Endian.little), 128);
      expect(data.getUint32(68, Endian.little), 2);
      expect(data.getUint32(128, Endian.little), 7);
      expect(data.getUint32(132, Endian.little), 8);
      expect(program.invoke(3, <Object?>[handles.readable]), isNull);
      expect(program.invoke(4, <Object?>[handles.writable]), isNull);
      expect(host.table.activeCount, 0);
    });

    test(
      'copies decoded string list future values through canonical memory',
      () {
        final component = Component.decode(
          _futureListStringTypeComponentBytes(),
        );
        expect(component.validate(), isEmpty);
        final host = ComponentAsyncHost();
        host.defineFutureTypeFromComponent<ComponentValueData>(
          component,
          1,
          'string-lists',
        );
        final program = _futureListStringMemoryHandleProgram(host);
        final handles = _unpackHandles(program.invoke(0, const <Object?>[]));
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final bytes = Uint8List.view(memory.buffer);
        final data = ByteData.view(memory.buffer);
        bytes.setAll(160, 'go'.codeUnits);
        bytes.setAll(176, 'hi'.codeUnits);
        data.setUint32(96, 160, Endian.little);
        data.setUint32(100, 2, Endian.little);
        data.setUint32(104, 176, Endian.little);
        data.setUint32(108, 2, Endian.little);
        data.setUint32(32, 96, Endian.little);
        data.setUint32(36, 2, Endian.little);

        expect(
          program.invokeWithMemory(1, memory, <Object?>[handles.writable, 32]),
          0,
        );
        final allocations = <int>[224, 256, 272];
        expect(
          program.invokeWithMemory(
            2,
            memory,
            <Object?>[handles.readable, 64],
            realloc: (oldPointer, oldSize, alignment, newSize) {
              expect(oldPointer, 0);
              expect(oldSize, 0);
              if (allocations.length == 3) {
                expect(alignment, 4);
                expect(newSize, 16);
              } else {
                expect(alignment, 1);
                expect(newSize, 2);
              }
              return allocations.removeAt(0);
            },
          ),
          0,
        );
        expect(data.getUint32(64, Endian.little), 224);
        expect(data.getUint32(68, Endian.little), 2);
        expect(data.getUint32(224, Endian.little), 256);
        expect(data.getUint32(228, Endian.little), 2);
        expect(data.getUint32(232, Endian.little), 272);
        expect(data.getUint32(236, Endian.little), 2);
        expect(String.fromCharCodes(bytes.sublist(256, 258)), 'go');
        expect(String.fromCharCodes(bytes.sublist(272, 274)), 'hi');
        expect(allocations, isEmpty);
        expect(program.invoke(3, <Object?>[handles.readable]), isNull);
        expect(program.invoke(4, <Object?>[handles.writable]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('rejects unaligned future memory copies', () {
      final u32Component = Component.decode(_futureU32TypeComponentBytes());
      expect(u32Component.validate(), isEmpty);
      final numberHost = ComponentAsyncHost();
      numberHost.defineFutureTypeFromComponent<int>(
        u32Component,
        0,
        'u32-future',
      );
      final u32Write = numberHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      );
      final numberFuture = ComponentFuture<int>('u32-future');
      final memory = Memory(const MemoryDescriptor(initial: 1));

      expect(
        () => u32Write.futureWriteFromMemory(numberFuture.writable, memory, 33),
        throwsStateError,
      );
    });

    test('validates indexed primitive stream element values', () {
      final component = Component.decode(
        _streamIndexedPrimitiveElementTypeComponentBytes(),
      );
      expect(component.validate(), isEmpty);
      final host = ComponentAsyncHost();
      host.defineStreamTypeFromComponent<Object>(
        component,
        1,
        'indexed-stream',
      );
      final newOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 1,
        ),
      );
      final writeOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 1,
        ),
      );
      final stream = newOperation.streamNew() as ComponentStream<Object>;

      expect(writeOperation.streamWrite(stream.writable, <Object>['ok']), 1);
      expect(
        () => writeOperation.streamWrite(stream.writable, <Object>[7]),
        throwsStateError,
      );
    });

    test(
      'validates indexed nested async stream element types before binding',
      () {
        final component = Component.decode(
          _streamIndexedNestedAsyncElementTypeComponentBytes(),
        );
        final errors = component.validate();

        expect(errors, hasLength(1));
        expect(errors.single.message, contains('nested async'));
        expect(errors.single.message, contains('stream element type'));
      },
    );
  });
}

Uint8List _canonicalBackpressureBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x08,
  0x03,
  0x02,
  0x24,
  0x25,
]);

Uint8List _deprecatedCanonicalBackpressureSetBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x08,
      0x02,
      0x01,
      0x08,
    ]);

Uint8List _canonicalStreamProgramBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x03,
  0x01,
  0x66,
  0x00,
  0x08,
  0x13,
  0x07,
  0x0e,
  0x00,
  0x0f,
  0x00,
  0x00,
  0x10,
  0x00,
  0x00,
  0x11,
  0x00,
  0x00,
  0x12,
  0x00,
  0x00,
  0x13,
  0x00,
  0x14,
  0x00,
]);

Uint8List _canonicalFutureProgramBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x03,
  0x01,
  0x65,
  0x00,
  0x08,
  0x13,
  0x07,
  0x15,
  0x00,
  0x16,
  0x00,
  0x00,
  0x17,
  0x00,
  0x00,
  0x18,
  0x00,
  0x00,
  0x19,
  0x00,
  0x00,
  0x1a,
  0x00,
  0x1b,
  0x00,
]);

Uint8List _streamStringTypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x04,
  0x01,
  0x66,
  0x01,
  0x73,
]);

Uint8List _streamListU32TypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x06,
  0x02,
  0x70,
  0x79,
  0x66,
  0x01,
  0x00,
]);

Uint8List _streamListStringTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x06,
      0x02,
      0x70,
      0x73,
      0x66,
      0x01,
      0x00,
    ]);

Uint8List _streamFlagsTypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x0c,
  0x02,
  0x6e,
  0x03,
  0x01,
  0x61,
  0x01,
  0x62,
  0x01,
  0x63,
  0x66,
  0x01,
  0x00,
]);

Uint8List _streamOptionU32TypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x06,
      0x02,
      0x6b,
      0x79,
      0x66,
      0x01,
      0x00,
    ]);

Uint8List _futureU32TypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x04,
  0x01,
  0x65,
  0x01,
  0x79,
]);

Uint8List _futureErrorContextTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x04,
      0x01,
      0x65,
      0x01,
      0x64,
    ]);

Uint8List _futureStringTypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x04,
  0x01,
  0x65,
  0x01,
  0x73,
]);

Uint8List _futureCharTypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x04,
  0x01,
  0x65,
  0x01,
  0x74,
]);

Uint8List _futureListU32TypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x06,
  0x02,
  0x70,
  0x79,
  0x65,
  0x01,
  0x00,
]);

Uint8List _futureListStringTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x06,
      0x02,
      0x70,
      0x73,
      0x65,
      0x01,
      0x00,
    ]);

Uint8List _streamBoolTypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x04,
  0x01,
  0x66,
  0x01,
  0x7f,
]);

Uint8List _streamU32TypeComponentBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x07,
  0x04,
  0x01,
  0x66,
  0x01,
  0x79,
]);

Uint8List _streamErrorContextTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x04,
      0x01,
      0x66,
      0x01,
      0x64,
    ]);

Uint8List _streamIndexedPrimitiveElementTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x05,
      0x02,
      0x73,
      0x66,
      0x01,
      0x00,
    ]);

Uint8List _streamIndexedNestedAsyncElementTypeComponentBytes() =>
    Uint8List.fromList(const <int>[
      0x00,
      0x61,
      0x73,
      0x6d,
      0x0d,
      0x00,
      0x01,
      0x00,
      0x07,
      0x07,
      0x02,
      0x66,
      0x01,
      0x79,
      0x66,
      0x01,
      0x00,
    ]);

final class _DropDuringIteration extends Iterable<int> {
  _DropDuringIteration({required this.onFirstValue});

  final void Function() onFirstValue;

  @override
  Iterator<int> get iterator => _DropDuringIterationIterator(onFirstValue);
}

final class _DropDuringIterationIterator implements Iterator<int> {
  _DropDuringIterationIterator(this._onFirstValue);

  final void Function() _onFirstValue;
  int _index = -1;

  @override
  int get current => _index + 1;

  @override
  bool moveNext() {
    _index++;
    if (_index == 0) {
      _onFirstValue();
    }
    return _index < 2;
  }
}

ComponentCanonicalAsyncHandleProgram _streamU32MemoryHandleProgram(
  ComponentAsyncHost host, {
  bool includeCancel = false,
  bool cancelIsAsync = true,
}) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      if (includeCancel) ...[
        host.bindCanonicalDefinition(
          ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.streamCancelRead,
            typeIndex: 0,
            isAsync: cancelIsAsync,
          ),
        ),
        host.bindCanonicalDefinition(
          ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.streamCancelWrite,
            typeIndex: 0,
            isAsync: cancelIsAsync,
          ),
        ),
      ],
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropReadable,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropWritable,
          typeIndex: 0,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _streamErrorContextMemoryHandleProgram(
  ComponentAsyncHost host,
) => _streamU32MemoryHandleProgram(host);

ComponentCanonicalAsyncHandleProgram _streamStringMemoryHandleProgram(
  ComponentAsyncHost host,
) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.realloc,
              index: 0,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.stringEncodingUtf16,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropReadable,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropWritable,
          typeIndex: 0,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _streamListU32MemoryHandleProgram(
  ComponentAsyncHost host,
) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.realloc,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropReadable,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropWritable,
          typeIndex: 1,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _streamListStringMemoryHandleProgram(
  ComponentAsyncHost host,
) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.realloc,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropReadable,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropWritable,
          typeIndex: 1,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _streamFlagsMemoryHandleProgram(
  ComponentAsyncHost host,
) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropReadable,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropWritable,
          typeIndex: 1,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _streamOptionU32MemoryHandleProgram(
  ComponentAsyncHost host,
) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamNew,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamWrite,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamRead,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropReadable,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.streamDropWritable,
          typeIndex: 1,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _streamU32MemoryCancelHandleProgram(
  ComponentAsyncHost host, {
  bool cancelIsAsync = true,
}) => _streamU32MemoryHandleProgram(
  host,
  includeCancel: true,
  cancelIsAsync: cancelIsAsync,
);

ComponentCanonicalAsyncHandleProgram _futureU32MemoryHandleProgram(
  ComponentAsyncHost host, {
  bool includeCancel = false,
  bool cancelIsAsync = true,
}) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureNew,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureRead,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      if (includeCancel) ...[
        host.bindCanonicalDefinition(
          ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.futureCancelRead,
            typeIndex: 0,
            isAsync: cancelIsAsync,
          ),
        ),
        host.bindCanonicalDefinition(
          ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.futureCancelWrite,
            typeIndex: 0,
            isAsync: cancelIsAsync,
          ),
        ),
      ],
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropReadable,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropWritable,
          typeIndex: 0,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _futureErrorContextMemoryHandleProgram(
  ComponentAsyncHost host,
) => _futureU32MemoryHandleProgram(host);

ComponentCanonicalAsyncHandleProgram _futureStringMemoryHandleProgram(
  ComponentAsyncHost host,
) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureNew,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureRead,
          typeIndex: 0,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.realloc,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropReadable,
          typeIndex: 0,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropWritable,
          typeIndex: 0,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _futureListU32MemoryHandleProgram(
  ComponentAsyncHost host,
) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureNew,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureRead,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.realloc,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropReadable,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropWritable,
          typeIndex: 1,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _futureListStringMemoryHandleProgram(
  ComponentAsyncHost host,
) {
  return ComponentCanonicalAsyncHandleProgram(
    operations: [
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureNew,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureWrite,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureRead,
          typeIndex: 1,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.realloc,
              index: 0,
            ),
          ],
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropReadable,
          typeIndex: 1,
        ),
      ),
      host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.futureDropWritable,
          typeIndex: 1,
        ),
      ),
    ],
  );
}

ComponentCanonicalAsyncHandleProgram _futureU32MemoryCancelHandleProgram(
  ComponentAsyncHost host, {
  bool cancelIsAsync = true,
}) => _futureU32MemoryHandleProgram(
  host,
  includeCancel: true,
  cancelIsAsync: cancelIsAsync,
);

ComponentAsyncEndpointHandles _unpackHandles(Object? packed) {
  final value = packed;
  expect(value, isA<int>());
  return ComponentAsyncEndpointHandles.unpack(value as int);
}

ComponentCanonicalDefinition _asyncDefinition(
  ComponentCanonicalKind kind, [
  int typeIndex = 0,
]) => ComponentCanonicalDefinition(kind: kind, typeIndex: typeIndex);
