import 'dart:async';

import 'package:test/test.dart';
import 'package:wasd/src/component/context.dart';
import 'package:wasd/src/component/task.dart';
import 'package:wasd/src/component/thread.dart';
import 'package:wasd/src/component/waitable_set.dart';
import 'package:wasd/src/component/model.dart';

void main() {
  group('ComponentThreadHost', () {
    test('reports implicit thread index and available parallelism', () {
      final host = ComponentThreadHost(availableParallelism: 4);
      final index = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadIndex,
        ),
      );
      final availableParallelism = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadAvailableParallelism,
          isShared: true,
        ),
      );

      expect(index.threadIndex(), 0);
      expect(availableParallelism.shared, isTrue);
      expect(availableParallelism.threadAvailableParallelism(), 4);
      expect(host.threadCount, 1);
    });

    test('delivers pending cancellation only from cancellable yield', () async {
      final waitableHost = ComponentWaitableHost();
      final taskHost = ComponentTaskHost(waitableHost: waitableHost);
      final threadHost = ComponentThreadHost(waitableHost: waitableHost);
      final nonCancellable = threadHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadYield,
        ),
      );
      final cancellable = threadHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadYield,
          isCancellable: true,
        ),
      );
      final task = taskHost.createTask(name: 'yield-cancellation')
        ..markStarted();

      await taskHost.runWithTaskAsync(task, () async {
        task.requestCancellation();

        expect(await nonCancellable.threadYield(), 0);
        expect(task.cancellationState, ComponentTaskCancellationState.pending);
        expect(await cancellable.threadYield(), 1);
        expect(
          task.cancellationState,
          ComponentTaskCancellationState.delivered,
        );
        expect(await cancellable.threadYield(), 0);
      });
    });

    test('runs with registered threads and their contexts', () {
      final contextHost = ComponentContextHost();
      final threadHost = ComponentThreadHost(contextHost: contextHost);
      final contextSet = contextHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextSet,
          contextIndex: 0,
        ),
      );
      final contextGet = contextHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextGet,
          contextIndex: 0,
        ),
      );
      final threadIndex = threadHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadIndex,
        ),
      );
      final worker = threadHost.createThread(
        name: 'worker',
        context: ComponentContext(name: 'worker-context', initialSlots: [9]),
      );

      contextSet.contextSet(3);

      final workerResult = threadHost.runWithThread(worker, () {
        expect(threadIndex.threadIndex(), worker.index);
        expect(contextGet.contextGet(), 9);
        contextSet.contextSet(12);
        return contextGet.contextGet();
      });

      expect(workerResult, 12);
      expect(worker.context.get(0), 12);
      expect(threadIndex.threadIndex(), 0);
      expect(contextGet.contextGet(), 3);
    });

    test('restores current thread and context after async scopes', () async {
      final contextHost = ComponentContextHost();
      final threadHost = ComponentThreadHost(contextHost: contextHost);
      final contextGet = contextHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextGet,
          contextIndex: 0,
        ),
      );
      final threadIndex = threadHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadIndex,
        ),
      );
      final worker = threadHost.createThread(
        name: 'async-worker',
        context: ComponentContext(
          name: 'async-worker-context',
          initialSlots: [44],
        ),
      );

      await expectLater(
        threadHost.runWithThreadAsync(worker, () async {
          await Future<void>.delayed(Duration.zero);
          return <int>[threadIndex.threadIndex(), contextGet.contextGet()];
        }),
        completion(<int>[worker.index, 44]),
      );

      expect(threadIndex.threadIndex(), 0);
      expect(contextGet.contextGet(), 0);
    });

    test('keeps overlapping async threads and contexts isolated', () async {
      final contextHost = ComponentContextHost();
      final threadHost = ComponentThreadHost(contextHost: contextHost);
      final contextGet = contextHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextGet,
          contextIndex: 0,
        ),
      );
      final threadIndex = threadHost.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadIndex,
        ),
      );
      final left = threadHost.createThread(
        name: 'left-thread',
        context: ComponentContext(
          name: 'left-thread-context',
          initialSlots: [100],
        ),
      );
      final right = threadHost.createThread(
        name: 'right-thread',
        context: ComponentContext(
          name: 'right-thread-context',
          initialSlots: [200],
        ),
      );
      final leftEntered = Completer<void>();
      final releaseLeft = Completer<void>();
      final rightEntered = Completer<void>();
      final releaseRight = Completer<void>();

      final leftResult = threadHost.runWithThreadAsync(left, () async {
        expect(threadIndex.threadIndex(), left.index);
        expect(contextGet.contextGet(), 100);
        leftEntered.complete();
        await releaseLeft.future;
        return <int>[threadIndex.threadIndex(), contextGet.contextGet()];
      });
      await leftEntered.future;

      final rightResult = threadHost.runWithThreadAsync(right, () async {
        expect(threadIndex.threadIndex(), right.index);
        expect(contextGet.contextGet(), 200);
        rightEntered.complete();
        await releaseRight.future;
        return <int>[threadIndex.threadIndex(), contextGet.contextGet()];
      });
      await rightEntered.future;

      try {
        releaseLeft.complete();
        expect(await leftResult, <int>[left.index, 100]);
      } finally {
        if (!releaseRight.isCompleted) {
          releaseRight.complete();
        }
      }
      expect(await rightResult, <int>[right.index, 200]);
      expect(threadIndex.threadIndex(), 0);
      expect(contextGet.contextGet(), 0);
    });

    test(
      'lets synchronous thread scopes override async current threads',
      () async {
        final contextHost = ComponentContextHost();
        final threadHost = ComponentThreadHost(contextHost: contextHost);
        final contextGet = contextHost.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.contextGet,
            contextIndex: 0,
          ),
        );
        final threadIndex = threadHost.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.threadIndex,
          ),
        );
        final outer = threadHost.createThread(
          name: 'outer-thread',
          context: ComponentContext(
            name: 'outer-thread-context',
            initialSlots: [33],
          ),
        );
        final nested = threadHost.createThread(
          name: 'nested-thread',
          context: ComponentContext(
            name: 'nested-thread-context',
            initialSlots: [66],
          ),
        );

        await threadHost.runWithThreadAsync(outer, () async {
          expect(threadIndex.threadIndex(), outer.index);
          expect(contextGet.contextGet(), 33);

          final nestedResult = threadHost.runWithThread(nested, () {
            return <int>[threadIndex.threadIndex(), contextGet.contextGet()];
          });

          expect(nestedResult, <int>[nested.index, 66]);
          expect(threadIndex.threadIndex(), outer.index);
          expect(contextGet.contextGet(), 33);
        });
      },
    );

    test('invokes thread programs by canonical definition order', () {
      final host = ComponentThreadHost(availableParallelism: 2);
      final program = ComponentCanonicalThreadProgram(
        operations: [
          host.bindCanonicalDefinition(
            const ComponentCanonicalDefinition(
              kind: ComponentCanonicalKind.threadIndex,
            ),
          ),
          host.bindCanonicalDefinition(
            const ComponentCanonicalDefinition(
              kind: ComponentCanonicalKind.threadAvailableParallelism,
            ),
          ),
        ],
      );

      expect(program.invoke(0, const <Object?>[]), 0);
      expect(program.invoke(1, const <Object?>[]), 2);
      expect(() => program.invoke(1, <Object?>[1]), throwsStateError);
      expect(() => program.invoke(9, const <Object?>[]), throwsStateError);
    });

    test('executes thread.yield asynchronously', () async {
      final host = ComponentThreadHost();
      final yielded = <String>[];
      final yieldOperation = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.threadYield,
        ),
      );

      final future = yieldOperation.threadYield().then((result) {
        yielded.add('done');
        return result;
      });

      expect(yielded, isEmpty);
      expect(await future, 0);
      expect(yielded, ['done']);

      final program = ComponentCanonicalThreadProgram(
        operations: [yieldOperation],
      );
      await expectLater(
        program.invokeAsync(0, const <Object?>[]),
        completion(0),
      );
      expect(
        () => program.invoke(0, const <Object?>[]),
        throwsUnsupportedError,
      );
    });

    test('validates host configuration and unsupported thread definitions', () {
      expect(
        () => ComponentThreadHost(availableParallelism: 0),
        throwsRangeError,
      );
      expect(
        () => ComponentThreadHost(availableParallelism: 0x100000000),
        throwsRangeError,
      );

      final host = ComponentThreadHost();
      for (final kind in const <ComponentCanonicalKind>[
        ComponentCanonicalKind.threadNewIndirect,
        ComponentCanonicalKind.threadResumeLater,
        ComponentCanonicalKind.threadSuspend,
        ComponentCanonicalKind.threadSuspendThenResume,
        ComponentCanonicalKind.threadYieldThenResume,
        ComponentCanonicalKind.threadSuspendThenPromote,
        ComponentCanonicalKind.threadYieldThenPromote,
        ComponentCanonicalKind.threadSpawnRef,
        ComponentCanonicalKind.threadSpawnIndirect,
      ]) {
        expect(
          () => host.bindCanonicalDefinition(
            ComponentCanonicalDefinition(kind: kind),
          ),
          throwsUnsupportedError,
          reason: kind.name,
        );
      }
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
