import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/src/component/subtask.dart';
import 'package:wasd/src/component/waitable_set.dart';
import 'package:wasd/src/component/model.dart';
import 'package:wasd/src/wasm/bindings.dart';

void main() {
  for (final viaEvent in [false, true]) {
    for (final failed in [false, true]) {
      for (final cleanupFails in [false, true]) {
        test(
          'subtask delivery preserves failure: event=$viaEvent failed=$failed cleanup=$cleanupFails',
          () {
            final original = StateError('original failure');
            final originalStack = StackTrace.fromString(
              'original failure stack',
            );
            final cleanup = StateError('cleanup failure');
            final cleanupStack = StackTrace.fromString('cleanup failure stack');
            var releases = 0;
            final subtask = ComponentSubtask();
            subtask.retainCanonicalBorrows(() {
              releases++;
              if (cleanupFails) {
                Error.throwWithStackTrace(cleanup, cleanupStack);
              }
            });
            final host = ComponentSubtaskHost();
            final waits = ComponentWaitableHost(
              table: host.table,
              waitableResolvers: [host.waitableForHandle],
            );
            final memory = Memory(const MemoryDescriptor(initial: 1));
            final handle = viaEvent ? host.insertSubtask(subtask) : 0;
            final set = viaEvent ? waits.waitableSetNew() : 0;
            if (viaEvent) waits.waitableJoin(handle, set);
            if (failed) {
              subtask.markFailed(original, originalStack);
            } else {
              subtask.markReturned(result: 42, hasResult: true);
            }
            Object? observed;
            StackTrace? observedStack;
            int? result;
            try {
              result = viaEvent
                  ? waits.waitableSetPollToMemory(set, memory, 32)
                  : subtask.deliverCanonicalResolve();
            } catch (error, stack) {
              observed = error;
              observedStack = stack;
            }
            expect(subtask.resolveDelivered, isTrue);
            expect(releases, 1);
            if (viaEvent) {
              expect(waits.waitableSetPollToMemory(set, memory, 32), 0);
              waits.waitableJoin(handle, 0);
              waits.waitableSetDrop(set);
              host.subtaskDrop(handle);
            }
            expect(() => subtask.deliverCanonicalResolve(), throwsStateError);
            expect(releases, 1);
            expect(host.table.activeCount, 0);
            if (failed) {
              expect(observed, same(original));
              expect(observedStack.toString(), originalStack.toString());
            } else if (cleanupFails) {
              expect(observed, same(cleanup));
              expect(observedStack.toString(), cleanupStack.toString());
            } else {
              expect(observed, isNull);
              expect(
                result,
                viaEvent
                    ? ComponentWaitableEventCode.subtask.value
                    : ComponentSubtaskState.returned.code,
              );
            }
          },
        );
      }
    }
  }

  group('ComponentSubtaskHost', () {
    test('returns already resolved subtask states from cancel', () {
      final host = ComponentSubtaskHost();
      final subtask = ComponentSubtask(
        name: 'returned',
        state: ComponentSubtaskState.returned,
      );
      final handle = host.insertSubtask(subtask);
      final cancel = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.subtaskCancel,
          isAsync: true,
        ),
      );
      final drop = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.subtaskDrop,
        ),
      );

      expect(cancel.subtaskCancel(handle), ComponentSubtaskState.returned.code);
      expect(() => cancel.subtaskCancel(handle), throwsStateError);
      expect(() => drop.subtaskDrop(handle), returnsNormally);
      expect(host.table.activeCount, 0);
    });

    test(
      'publishes async cancelled subtask events through waitable sets',
      () async {
        final host = ComponentSubtaskHost();
        final waitableHost = ComponentWaitableHost(
          table: host.table,
          waitableResolvers: [host.waitableForHandle],
        );
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final data = ByteData.view(memory.buffer);
        final subtask = ComponentSubtask(name: 'blocked-cancel');
        final handle = host.insertSubtask(subtask);
        final set = waitableHost.waitableSetNew();
        waitableHost.waitableJoin(handle, set);
        final cancel = host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.subtaskCancel,
            isAsync: true,
          ),
        );
        final drop = host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.subtaskDrop,
          ),
        );

        expect(cancel.subtaskCancel(handle), componentSubtaskBlocked);
        expect(() => cancel.subtaskCancel(handle), throwsStateError);

        subtask.cancelBeforeStarted();

        await expectLater(
          waitableHost.waitableSetWaitToMemory(set, memory, 64),
          completion(ComponentWaitableEventCode.subtask.value),
        );
        expect(data.getUint32(64, Endian.little), handle);
        expect(
          data.getUint32(68, Endian.little),
          ComponentSubtaskState.cancelledBeforeStarted.code,
        );
        expect(subtask.resolveDelivered, isTrue);

        waitableHost.waitableJoin(handle, 0);
        waitableHost.waitableSetDrop(set);
        expect(() => drop.subtaskDrop(handle), returnsNormally);
        expect(host.table.activeCount, 0);
      },
    );

    test(
      'keeps started progress separate from async cancellation resolution',
      () async {
        final host = ComponentSubtaskHost();
        final waitableHost = ComponentWaitableHost(
          table: host.table,
          waitableResolvers: [host.waitableForHandle],
        );
        final memory = Memory(const MemoryDescriptor(initial: 1));
        final data = ByteData.view(memory.buffer);
        final subtask = ComponentSubtask(name: 'started-cancel');
        final handle = host.insertSubtask(subtask);
        final set = waitableHost.waitableSetNew();
        waitableHost.waitableJoin(handle, set);
        final cancel = host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.subtaskCancel,
            isAsync: true,
          ),
        );
        final drop = host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.subtaskDrop,
          ),
        );

        subtask.markStarted();

        expect(cancel.subtaskCancel(handle), componentSubtaskBlocked);
        expect(
          waitableHost.waitableSetPollToMemory(set, memory, 128),
          ComponentWaitableEventCode.subtask.value,
        );
        expect(data.getUint32(128, Endian.little), handle);
        expect(
          data.getUint32(132, Endian.little),
          ComponentSubtaskState.started.code,
        );

        subtask.cancelBeforeReturned();

        await expectLater(
          waitableHost.waitableSetWaitToMemory(set, memory, 128),
          completion(ComponentWaitableEventCode.subtask.value),
        );
        expect(data.getUint32(128, Endian.little), handle);
        expect(
          data.getUint32(132, Endian.little),
          ComponentSubtaskState.cancelledBeforeReturned.code,
        );

        waitableHost.waitableJoin(handle, 0);
        waitableHost.waitableSetDrop(set);
        expect(() => drop.subtaskDrop(handle), returnsNormally);
        expect(host.table.activeCount, 0);
      },
    );

    test(
      'waits for non-async subtask cancellation through invokeAsync',
      () async {
        final host = ComponentSubtaskHost();
        final subtask = ComponentSubtask(name: 'sync-cancel');
        final handle = host.insertSubtask(subtask);
        final program = ComponentCanonicalSubtaskProgram(
          operations: [
            host.bindCanonicalDefinition(
              const ComponentCanonicalDefinition(
                kind: ComponentCanonicalKind.subtaskCancel,
                isAsync: false,
              ),
            ),
            host.bindCanonicalDefinition(
              const ComponentCanonicalDefinition(
                kind: ComponentCanonicalKind.subtaskDrop,
              ),
            ),
          ],
        );
        var completed = false;

        final pending = program.invokeAsync(0, <Object?>[handle])
          ..then((_) {
            completed = true;
          });
        await Future<void>.delayed(Duration.zero);

        expect(completed, isFalse);
        expect(() => program.invoke(0, <Object?>[handle]), throwsStateError);

        subtask.cancelBeforeStarted();

        await expectLater(
          pending,
          completion(ComponentSubtaskState.cancelledBeforeStarted.code),
        );
        expect(completed, isTrue);
        expect(program.invoke(1, <Object?>[handle]), isNull);
        expect(host.table.activeCount, 0);
      },
    );

    test('non-async cancellation waits past started progress', () async {
      final host = ComponentSubtaskHost();
      final subtask = ComponentSubtask(name: 'sync-started-cancel');
      final handle = host.insertSubtask(subtask);
      final program = ComponentCanonicalSubtaskProgram(
        operations: [
          host.bindCanonicalDefinition(
            const ComponentCanonicalDefinition(
              kind: ComponentCanonicalKind.subtaskCancel,
              isAsync: false,
            ),
          ),
          host.bindCanonicalDefinition(
            const ComponentCanonicalDefinition(
              kind: ComponentCanonicalKind.subtaskDrop,
            ),
          ),
        ],
      );
      var completed = false;

      subtask.markStarted();

      final pending = program.invokeAsync(0, <Object?>[handle])
        ..then((_) {
          completed = true;
        });
      await Future<void>.delayed(Duration.zero);

      expect(completed, isFalse);

      subtask.cancelBeforeReturned();

      await expectLater(
        pending,
        completion(ComponentSubtaskState.cancelledBeforeReturned.code),
      );
      expect(completed, isTrue);
      expect(program.invoke(1, <Object?>[handle]), isNull);
      expect(host.table.activeCount, 0);
    });

    test('rejects starting after cancellation was requested', () {
      final host = ComponentSubtaskHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      final memory = Memory(const MemoryDescriptor(initial: 1));
      final subtask = ComponentSubtask(name: 'cancel-before-start');
      final handle = host.insertSubtask(subtask);
      final set = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handle, set);
      final cancel = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.subtaskCancel,
          isAsync: true,
        ),
      );

      expect(cancel.subtaskCancel(handle), componentSubtaskBlocked);
      expect(() => subtask.markStarted(), throwsStateError);

      subtask.cancelBeforeStarted();
      expect(
        waitableHost.waitableSetPollToMemory(set, memory, 160),
        ComponentWaitableEventCode.subtask.value,
      );
      waitableHost.waitableJoin(handle, 0);
      waitableHost.waitableSetDrop(set);
      expect(() => host.subtaskDrop(handle), returnsNormally);
      expect(host.table.activeCount, 0);
    });

    test('rejects non-async cancellation while joined to a waitable set', () {
      final host = ComponentSubtaskHost();
      final waitableHost = ComponentWaitableHost(
        table: host.table,
        waitableResolvers: [host.waitableForHandle],
      );
      final subtask = ComponentSubtask(
        name: 'joined',
        state: ComponentSubtaskState.returned,
      );
      final handle = host.insertSubtask(subtask);
      final set = waitableHost.waitableSetNew();
      waitableHost.waitableJoin(handle, set);
      final cancel = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.subtaskCancel,
          isAsync: false,
        ),
      );

      expect(() => cancel.subtaskCancel(handle), throwsStateError);

      expect(
        waitableHost.waitableSetPollToMemory(
          set,
          Memory(const MemoryDescriptor(initial: 1)),
          96,
        ),
        ComponentWaitableEventCode.subtask.value,
      );
      waitableHost.waitableJoin(handle, 0);
      waitableHost.waitableSetDrop(set);
      expect(() => host.subtaskDrop(handle), returnsNormally);
      expect(host.table.activeCount, 0);
    });

    test('binds canonical subtask programs and rejects other definitions', () {
      final host = ComponentSubtaskHost();
      final program = ComponentCanonicalSubtaskProgram(
        operations: [
          host.bindCanonicalDefinition(
            const ComponentCanonicalDefinition(
              kind: ComponentCanonicalKind.subtaskCancel,
              isAsync: true,
            ),
          ),
          host.bindCanonicalDefinition(
            const ComponentCanonicalDefinition(
              kind: ComponentCanonicalKind.subtaskDrop,
            ),
          ),
        ],
      );
      final subtask = ComponentSubtask(
        name: 'program-returned',
        state: ComponentSubtaskState.returned,
      );
      final handle = host.insertSubtask(subtask);

      expect(
        program.invoke(0, <Object?>[handle]),
        ComponentSubtaskState.returned.code,
      );
      expect(program.invoke(1, <Object?>[handle]), isNull);
      expect(host.table.activeCount, 0);
      expect(
        () => host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.waitableSetNew,
          ),
        ),
        throwsUnsupportedError,
      );
    });
  });
}
