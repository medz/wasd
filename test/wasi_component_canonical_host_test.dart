import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/src/component/canonical_host.dart';
import 'package:wasd/src/component/subtask.dart';
import 'package:wasd/src/component/task.dart';
import 'package:wasd/src/component/waitable_set.dart';
import 'package:wasd/src/component/model.dart';
import 'package:wasd/src/wasm/memory.dart';

void main() {
  group('ComponentCanonicalHost', () {
    test('invokes mixed canonical operations by canonical index', () {
      final host = ComponentCanonicalHost(availableParallelism: 3);
      final dropped = <int>[];
      host.resourceHost.defineResourceType<int>(
        0,
        'descriptor',
        onDrop: dropped.add,
      );
      final program = host.bindCanonicalDefinitions(const [
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.resourceNew,
          typeIndex: 0,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.resourceRep,
          typeIndex: 0,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextSet,
          contextIndex: 0,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextGet,
          contextIndex: 0,
        ),
        ComponentCanonicalDefinition(kind: ComponentCanonicalKind.threadIndex),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadAvailableParallelism,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.errorContextNew,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.errorContextDebugMessage,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.errorContextDrop,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.resourceDrop,
          typeIndex: 0,
        ),
      ]);

      expect(program.operations.map((operation) => operation.kind), [
        ComponentCanonicalKind.resourceNew,
        ComponentCanonicalKind.resourceRep,
        ComponentCanonicalKind.contextSet,
        ComponentCanonicalKind.contextGet,
        ComponentCanonicalKind.threadIndex,
        ComponentCanonicalKind.threadAvailableParallelism,
        ComponentCanonicalKind.errorContextNew,
        ComponentCanonicalKind.errorContextDebugMessage,
        ComponentCanonicalKind.errorContextDrop,
        ComponentCanonicalKind.resourceDrop,
      ]);

      final resource = program.invoke(0, <Object?>[77]);

      expect(program.invoke(1, <Object?>[resource]), 77);
      expect(program.invoke(2, <Object?>[1234]), isNull);
      expect(program.invoke(3, const <Object?>[]), 1234);
      expect(program.invoke(4, const <Object?>[]), 0);
      expect(program.invoke(5, const <Object?>[]), 3);

      final errorContext = program.invoke(6, <Object?>['bad descriptor']);

      expect(program.invoke(7, <Object?>[errorContext]), 'bad descriptor');
      expect(program.invoke(8, <Object?>[errorContext]), isNull);
      expect(program.invoke(9, <Object?>[resource]), isNull);
      expect(dropped, [77]);
      expect(() => program.invoke(10, const <Object?>[]), throwsStateError);
    });

    test('invokes error-context operations through canonical memory', () {
      final host = ComponentCanonicalHost();
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final bytes = Uint8List.view(memory.buffer);
      final data = ByteData.view(memory.buffer);
      bytes.setAll(32, 'component failed'.codeUnits);
      final program = host.bindCanonicalDefinitions(const [
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.errorContextNew,
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.errorContextDebugMessage,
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
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.errorContextDrop,
        ),
      ]);

      final handle = program.invokeWithMemory(0, memory, const <Object?>[
        32,
        16,
      ]);
      expect(
        program.invokeWithMemory(
          1,
          memory,
          <Object?>[handle],
          resultPointer: 64,
          realloc: (oldPointer, oldSize, alignment, newSize) {
            expect(oldPointer, 0);
            expect(oldSize, 0);
            expect(alignment, 1);
            expect(newSize, 16);
            return 128;
          },
        ),
        isNotNull,
      );
      expect(data.getUint32(64, Endian.little), 128);
      expect(data.getUint32(68, Endian.little), 16);
      expect(String.fromCharCodes(bytes.sublist(128, 144)), 'component failed');
      expect(program.invokeWithMemory(2, memory, <Object?>[handle]), isNull);
      expect(() => program.invoke(1, <Object?>[handle]), throwsStateError);
    });

    test('invokes direct task.return through canonical flat scalars', () {
      final host = ComponentCanonicalHost();
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final bytes = Uint8List.view(memory.buffer);
      bytes.setAll(96, 'task'.codeUnits);
      final task = host.taskHost.createTask(name: 'canonical-task');
      final program = host.bindCanonicalDefinitions(const [
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.taskReturn,
          result: ComponentCanonicalResult.value(
            ComponentValueType.primitive(ComponentPrimitiveValueType.string),
          ),
          options: [
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.stringEncodingUtf8,
            ),
            ComponentCanonicalOption(
              kind: ComponentCanonicalOptionKind.memory,
              index: 0,
            ),
          ],
        ),
      ]);

      host.taskHost.runWithTask(task, () {
        expect(program.invoke(0, const <Object?>[96, 4]), isNull);
      });

      expect(task.state, ComponentTaskState.returned);
      expect(task.result, const <Object?>[96, 4]);
    });

    test('shares table and waitable resolvers across component hosts', () {
      final host = ComponentCanonicalHost();
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final data = ByteData.view(memory.buffer);
      final subtask = ComponentSubtask(name: 'caller-subtask');
      final subtaskHandle = host.subtaskHost.insertSubtask(subtask);
      final program = host.bindCanonicalDefinitions(const [
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.waitableSetNew,
        ),
        ComponentCanonicalDefinition(kind: ComponentCanonicalKind.waitableJoin),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.waitableSetPoll,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.waitableSetDrop,
        ),
        ComponentCanonicalDefinition(kind: ComponentCanonicalKind.subtaskDrop),
      ]);
      final waitableSet = program.invoke(0, const <Object?>[])! as int;

      expect(program.invoke(1, <Object?>[subtaskHandle, waitableSet]), isNull);

      subtask.markReturned(result: 42, hasResult: true);

      expect(
        program.invokeWithMemory(2, memory, <Object?>[waitableSet, 64]),
        ComponentWaitableEventCode.subtask.value,
      );
      expect(data.getUint32(64, Endian.little), subtaskHandle);
      expect(
        data.getUint32(68, Endian.little),
        ComponentSubtaskState.returned.code,
      );

      expect(program.invoke(1, <Object?>[subtaskHandle, 0]), isNull);
      expect(program.invoke(3, <Object?>[waitableSet]), isNull);
      expect(program.invoke(4, <Object?>[subtaskHandle]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('separates unsupported definitions from adapter requirements', () {
      final host = ComponentCanonicalHost();

      expect(
        host.supportsCanonicalKind(ComponentCanonicalKind.threadYield),
        isTrue,
      );
      expect(
        host.supportsCanonicalKind(ComponentCanonicalKind.threadIndex),
        isTrue,
      );
      expect(
        host.supportsCanonicalKind(ComponentCanonicalKind.threadSuspend),
        isFalse,
      );
      expect(
        () => host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.threadSuspend,
          ),
        ),
        throwsUnsupportedError,
      );
      expect(
        () => host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.lower,
          ),
        ),
        throwsA(isA<ComponentCanonicalHostAdapterException>()),
      );
    });

    test('binds thread.yield as an asynchronous canonical operation', () async {
      final host = ComponentCanonicalHost();
      final operation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadYield,
        ),
      );
      final yielded = <String>[];

      final future = operation.invokeAsync(const <Object?>[]).then((result) {
        yielded.add('done');
        return result;
      });

      expect(yielded, isEmpty);
      expect(await future, 0);
      expect(yielded, ['done']);
      expect(() => operation.invoke(const <Object?>[]), throwsUnsupportedError);
    });

    test('reports all unsupported canonical definitions before binding', () {
      final host = ComponentCanonicalHost();
      final definitions = const [
        ComponentCanonicalDefinition(kind: ComponentCanonicalKind.threadIndex),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.lower,
          functionIndex: 0,
          typeIndex: 0,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadSuspend,
        ),
        ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.errorContextDrop,
        ),
      ];

      final unsupported = host.unsupportedCanonicalDefinitions(definitions);

      expect(unsupported, hasLength(1));
      expect(unsupported.map((definition) => definition.canonicalIndex), [2]);
      expect(unsupported.map((definition) => definition.kind), [
        ComponentCanonicalKind.threadSuspend,
      ]);
      expect(
        () => host.bindCanonicalDefinitions(definitions),
        throwsA(
          isA<ComponentCanonicalHostUnsupportedException>()
              .having(
                (error) => error.definitions.map(
                  (definition) => definition.canonicalIndex,
                ),
                'canonical indexes',
                [2],
              )
              .having(
                (error) =>
                    error.definitions.map((definition) => definition.kind),
                'canonical kinds',
                [ComponentCanonicalKind.threadSuspend],
              )
              .having(
                (error) => error.toString(),
                'message',
                allOf(contains('canonical[2].threadSuspend')),
              ),
        ),
      );
    });

    test('reports canonical kind capabilities by runtime area', () {
      final host = ComponentCanonicalHost();

      final capabilities = host.canonicalKindCapabilities;

      expect(
        capabilities.map((capability) => capability.kind),
        ComponentCanonicalKind.values,
      );

      final streamRead = host.canonicalKindCapability(
        ComponentCanonicalKind.streamRead,
      );
      expect(streamRead.isSupported, isTrue);
      expect(streamRead.area, ComponentCanonicalCapabilityArea.asyncValue);
      expect(streamRead.unsupportedReason, isNull);

      final lower = host.canonicalKindCapability(ComponentCanonicalKind.lower);
      expect(lower.isSupported, isTrue);
      expect(lower.area, ComponentCanonicalCapabilityArea.adapterGeneration);
      expect(lower.unsupportedReason, isNull);
      expect(host.supportsCanonicalKind(ComponentCanonicalKind.lower), isTrue);

      final threadSuspend = host.canonicalKindCapability(
        ComponentCanonicalKind.threadSuspend,
      );
      expect(threadSuspend.isSupported, isFalse);
      expect(
        threadSuspend.area,
        ComponentCanonicalCapabilityArea.threadScheduling,
      );
      expect(threadSuspend.unsupportedReason, contains('task scheduling'));

      expect(
        host
            .canonicalKindCapability(ComponentCanonicalKind.errorContextNew)
            .area,
        ComponentCanonicalCapabilityArea.errorContext,
      );
      expect(
        () => capabilities.add(
          const ComponentCanonicalKindCapability(
            kind: ComponentCanonicalKind.resourceNew,
            area: ComponentCanonicalCapabilityArea.resource,
          ),
        ),
        throwsUnsupportedError,
      );
    });

    test('prepares a reusable component binding plan', () {
      final component = Component.decode(_canonicalContextGetBytes());
      final host = ComponentCanonicalHost();

      expect(component.validate(), isEmpty);

      final plan = host.prepareComponent(component);

      expect(plan.canBind, isTrue);
      expect(plan.validationErrors, isEmpty);
      expect(plan.unsupportedDefinitions, isEmpty);
      expect(plan.canonicalDefinitions.map((definition) => definition.kind), [
        ComponentCanonicalKind.contextGet,
      ]);
      expect(
        () => plan.canonicalDefinitions.add(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.contextSet,
            contextIndex: 0,
          ),
        ),
        throwsUnsupportedError,
      );

      final program = plan.bind();
      final secondProgram = plan.bind();

      expect(program.operations.map((operation) => operation.kind), [
        ComponentCanonicalKind.contextGet,
      ]);
      expect(secondProgram, isNot(same(program)));
      expect(program.invoke(0, const <Object?>[]), 0);
      expect(secondProgram.invoke(0, const <Object?>[]), 0);
    });

    test('validates decoded components before canonical binding', () {
      final component = Component.decode(
        _canonicalContextGetOutOfRangeComponentBytes(),
      );
      final host = ComponentCanonicalHost();
      final plan = host.prepareComponent(component);

      expect(component.validate(), isNotEmpty);
      expect(plan.canBind, isFalse);
      expect(plan.validationErrors, hasLength(1));
      expect(plan.unsupportedDefinitions, isEmpty);
      expect(
        () => plan.bind(),
        throwsA(
          isA<ComponentCanonicalHostValidationException>()
              .having((error) => error.errors, 'errors', hasLength(1))
              .having(
                (error) => error.errors.single.path,
                'path',
                'canonical[0].context',
              ),
        ),
      );
      expect(
        () => host.bindComponent(component),
        throwsA(
          isA<ComponentCanonicalHostValidationException>()
              .having((error) => error.errors, 'errors', hasLength(1))
              .having(
                (error) => error.errors.single.path,
                'path',
                'canonical[0].context',
              )
              .having(
                (error) => error.toString(),
                'message',
                contains('context index must be less than 2'),
              ),
        ),
      );
    });
  });
}

Uint8List _canonicalContextGetOutOfRangeComponentBytes() =>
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
      0x04,
      0x01,
      0x0a,
      0x7f,
      0x02,
    ]);

Uint8List _canonicalContextGetBytes() => Uint8List.fromList(const <int>[
  0x00,
  0x61,
  0x73,
  0x6d,
  0x0d,
  0x00,
  0x01,
  0x00,
  0x08,
  0x04,
  0x01,
  0x0a,
  0x7f,
  0x00,
]);
