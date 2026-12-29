import 'dart:async';

import 'package:test/test.dart';
import 'package:wasd/src/component/resource_table.dart';
import 'package:wasd/wasm.dart' show WasmLimitError;

void main() {
  group('WASIComponentResourceTable', () {
    test('resource limit includes borrows and restores capacity on drop', () {
      final table = WASIComponentResourceTable(maxHandles: 1);
      final type = table.defineType<String>('resource');
      final handle = table.insert(type, 'first');
      final call = table.createBorrowCallScope();
      expect(() => call.lowerHandle(handle), throwsA(isA<WasmLimitError>()));
      call.close();
      expect(() => table.insert(type, 'next'), throwsA(isA<WasmLimitError>()));
      table.drop(type, handle);
      final next = table.insert(type, 'next');
      expect(table.get(type, next), 'next');
      table.drop(type, next);
    });

    test('canonical borrow parents retain self and cycle checks', () {
      final table = WASIComponentResourceTable();
      final type = table.defineType<String>('resource');
      final parent = table.insert(type, 'parent');
      final child = table.insert(type, 'child');
      table.attachChild(parent, child);
      final call = table.createBorrowCallScope();
      final parentAlias = call.lowerHandle(parent);
      final childAlias = call.lowerHandle(child);
      expect(() => table.attachChild(parentAlias, parent), throwsStateError);
      expect(() => table.attachChild(childAlias, parent), throwsStateError);
      call.close();
      expect(() => table.drop(type, parent), throwsStateError);
      table.drop(type, child);
      table.drop(type, parent);
      expect(table.activeCount, 0);
    });

    test(
      'canonical borrow parents retain allocation scope boundaries',
      () async {
        final table = WASIComponentResourceTable();
        final type = table.defineType<String>('resource');
        final call = table.createBorrowCallScope();
        late int parent, alias, child;
        late WASIComponentResourceScopeLease parentLease, childLease;
        await table.runScoped(() {
          parent = table.insert(type, 'parent');
          alias = call.lowerHandle(parent);
          parentLease = table.retainCurrentScope();
        });
        await table.runScoped(() {
          child = table.insert(type, 'child');
          childLease = table.retainCurrentScope();
        });
        expect(() => table.attachChild(alias, child), throwsStateError);
        call.close();
        table.drop(type, child);
        table.drop(type, parent);
        childLease.release();
        parentLease.release();
        expect(table.activeCount, 0);
      },
    );

    for (final chained in [false, true]) {
      for (final existingChild in [false, true]) {
        test(
          'children derived from canonical borrows retain their owner ($chained/$existingChild)',
          () {
            final table = WASIComponentResourceTable();
            final dropped = <String>[];
            final type = table.defineType<String>(
              'resource',
              onDrop: dropped.add,
            );
            final owner = table.insert(type, 'owner');
            final existing = existingChild
                ? table.insert(type, 'existing')
                : null;
            if (existing != null) table.attachChild(owner, existing);
            final first = table.createBorrowCallScope();
            final firstAlias = first.lowerHandle(owner);
            final second = chained ? table.createBorrowCallScope() : null;
            final alias = second?.lowerHandle(firstAlias) ?? firstAlias;
            final child = table.insert(type, 'child');
            table.attachChild(alias, child);
            second?.close();
            first.close();
            expect(table.contains(firstAlias), isFalse);
            expect(table.contains(alias), isFalse);
            expect(table.get(type, child), 'child');
            expect(
              dropped,
              isEmpty,
              reason: 'releasing a borrow never drops its owner or child',
            );
            expect(() => table.drop(type, owner), throwsStateError);
            table.drop(type, child);
            if (existing != null) {
              expect(() => table.drop(type, owner), throwsStateError);
              table.drop(type, existing);
            }
            table.drop(type, owner);
            expect(dropped, ['child', if (existingChild) 'existing', 'owner']);
            expect(table.activeCount, 0);
          },
        );
      }
    }

    test('allocates typed resources and rejects wrong resource types', () {
      final table = WASIComponentResourceTable();
      final cliType = table.defineType<String>('cli');

      final handle = table.insert<String>(cliType, 'cli');

      expect(table.activeCount, 1);
      expect(table.contains(handle), isTrue);
      expect(table.containsType(cliType, handle), isTrue);
      expect(table.get<String>(cliType, handle), 'cli');
      expect(table.contains(42), isFalse);
      expect(() => table.drop<String>(cliType, 42), throwsStateError);
    });

    test('keeps nominal resource types separate from Dart value types', () {
      final table = WASIComponentResourceTable();
      final inputStreamType = table.defineType<int>('input-stream');
      final outputStreamType = table.defineType<int>('output-stream');

      final handle = table.insert<int>(inputStreamType, 7);

      expect(table.get<int>(inputStreamType, handle), 7);
      expect(table.containsType(inputStreamType, handle), isTrue);
      expect(table.containsType(outputStreamType, handle), isFalse);
      expect(() => table.get<int>(outputStreamType, handle), throwsStateError);
      expect(() => table.drop<int>(outputStreamType, handle), throwsStateError);

      table.drop<int>(inputStreamType, handle);
      expect(table.activeCount, 0);
    });

    test('rejects resource types from other tables', () {
      final first = WASIComponentResourceTable();
      final second = WASIComponentResourceTable();
      final firstType = first.defineType<int>('first');
      final secondType = second.defineType<int>('second');

      final handle = first.insert<int>(firstType, 1);

      expect(() => first.insert<int>(secondType, 2), throwsStateError);
      expect(() => first.get<int>(secondType, handle), throwsStateError);
      expect(() => first.drop<int>(secondType, handle), throwsStateError);

      first.drop<int>(firstType, handle);
      expect(first.activeCount, 0);
    });

    test('drops resources once and invalidates stale handles', () {
      final table = WASIComponentResourceTable();
      final dropped = <String>[];
      final streamType = table.defineType<String>(
        'stream',
        onDrop: dropped.add,
      );

      final handle = table.insert<String>(streamType, 'stream');

      table.drop<String>(streamType, handle);

      expect(table.activeCount, 0);
      expect(table.contains(handle), isFalse);
      expect(dropped, ['stream']);
      expect(() => table.get<String>(streamType, handle), throwsStateError);
      expect(() => table.drop<String>(streamType, handle), throwsStateError);

      final reused = table.insert<String>(streamType, 'future');

      expect(reused, isNot(handle));
      expect(table.get<String>(streamType, reused), 'future');
      expect(() => table.get<String>(streamType, handle), throwsStateError);
    });

    test('takes ownership without invoking the resource destructor', () {
      final table = WASIComponentResourceTable();
      final dropped = <String>[];
      final streamType = table.defineType<String>(
        'stream',
        onDrop: dropped.add,
      );
      final handle = table.insert<String>(streamType, 'stream');

      expect(table.take<String>(streamType, handle), 'stream');
      expect(table.activeCount, 0);
      expect(table.contains(handle), isFalse);
      expect(dropped, isEmpty);
      expect(() => table.take<String>(streamType, handle), throwsStateError);
    });

    test('cleans scoped resources in reverse order', () async {
      final table = WASIComponentResourceTable();
      final dropped = <String>[];
      final resourceType = table.defineType<String>(
        'resource',
        onDrop: dropped.add,
      );
      final persistent = table.insertPersistent<String>(
        resourceType,
        'persistent',
      );

      await table.runScoped(() async {
        table.insert<String>(resourceType, 'first');
        table.insert<String>(resourceType, 'second');
      });

      expect(dropped, ['second', 'first']);
      expect(table.activeCount, 1);
      expect(table.get<String>(resourceType, persistent), 'persistent');
    });

    test('continues scoped cleanup after a destructor throws', () async {
      final table = WASIComponentResourceTable();
      final dropped = <String>[];
      final resourceType = table.defineType<String>(
        'resource',
        onDrop: (resource) {
          dropped.add(resource);
          if (resource == 'second') {
            throw StateError('drop failed');
          }
        },
      );

      await expectLater(
        table.runScoped(() async {
          table.insert<String>(resourceType, 'first');
          table.insert<String>(resourceType, 'second');
          table.insert<String>(resourceType, 'third');
        }),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'drop failed',
          ),
        ),
      );

      expect(dropped, ['third', 'second', 'first']);
      expect(table.activeCount, 0);
    });

    test('preserves callback errors when scoped destructors throw', () async {
      final table = WASIComponentResourceTable();
      final dropped = <String>[];
      final resourceType = table.defineType<String>(
        'resource',
        onDrop: (resource) {
          dropped.add(resource);
          if (resource == 'second') {
            throw StateError('drop failed');
          }
        },
      );

      await expectLater(
        table.runScoped<void>(() async {
          table.insert<String>(resourceType, 'first');
          table.insert<String>(resourceType, 'second');
          throw ArgumentError('callback failed');
        }),
        throwsA(
          isA<ArgumentError>().having(
            (error) => error.message,
            'message',
            'callback failed',
          ),
        ),
      );

      expect(dropped, ['second', 'first']);
      expect(table.activeCount, 0);
    });

    test(
      'rejects allocations from asynchronous work after scope close',
      () async {
        final table = WASIComponentResourceTable();
        final resourceType = table.defineType<String>('resource');
        final release = Completer<void>();
        late Future<int> lateAllocation;

        await table.runScoped<void>(() {
          lateAllocation = release.future.then(
            (_) => table.insert<String>(resourceType, 'late'),
          );
        });
        release.complete();

        await expectLater(lateAllocation, throwsStateError);
        expect(table.activeCount, 0);
      },
    );

    test('retains a resource scope until its lease is released', () async {
      final table = WASIComponentResourceTable();
      final dropped = <String>[];
      final resourceType = table.defineType<String>(
        'leased-resource',
        onDrop: dropped.add,
      );
      late WASIComponentResourceScopeLease lease;
      late int Function(String value) allocate;

      await table.runScoped<void>(() {
        lease = table.retainCurrentScope();
        allocate = Zone.current.bindUnaryCallback(
          (value) => table.insert<String>(resourceType, value),
        );
      });

      expect(dropped, isEmpty);
      expect(table.activeCount, 0);
      expect(allocate('late'), isPositive);
      expect(table.activeCount, 1);

      lease.release();
      lease.release();

      expect(dropped, <String>['late']);
      expect(table.activeCount, 0);
      expect(() => allocate('closed'), throwsStateError);
    });

    test('isolates resource access across nested scopes', () async {
      final table = WASIComponentResourceTable();
      final parentType = table.defineType<String>('parent');
      final childType = table.defineType<String>('child');

      await table.runScoped<void>(() async {
        final parent = table.insert<String>(parentType, 'parent');

        await table.runScoped<void>(() async {
          final child = table.insert<String>(childType, 'child');

          expect(() => table.get<String>(parentType, parent), throwsStateError);
          expect(
            () => table.drop<String>(parentType, parent),
            throwsStateError,
          );
          expect(() => table.attachChild(parent, child), throwsStateError);
        });

        expect(table.get<String>(parentType, parent), 'parent');
      });

      expect(table.activeCount, 0);
    });

    test('keeps persistent resources inaccessible to runtime scopes', () async {
      final table = WASIComponentResourceTable();
      final resourceType = table.defineType<String>('resource');
      final persistent = table.insertPersistent<String>(
        resourceType,
        'persistent',
      );

      await table.runScoped<void>(() async {
        expect(
          () => table.get<String>(resourceType, persistent),
          throwsStateError,
        );
        expect(
          () => table.drop<String>(resourceType, persistent),
          throwsStateError,
        );
      });

      expect(table.get<String>(resourceType, persistent), 'persistent');
      table.drop<String>(resourceType, persistent);
      expect(table.activeCount, 0);
    });

    test('keeps concurrent resource scopes isolated', () async {
      final table = WASIComponentResourceTable();
      final resourceType = table.defineType<String>('resource');
      final firstReady = Completer<void>();
      final secondReady = Completer<void>();
      final releaseFirst = Completer<void>();
      final releaseSecond = Completer<void>();
      late int firstHandle;
      late int secondHandle;

      final first = table.runScoped(() async {
        firstHandle = table.insert<String>(resourceType, 'first');
        firstReady.complete();
        await releaseFirst.future;
      });
      final second = table.runScoped(() async {
        secondHandle = table.insert<String>(resourceType, 'second');
        secondReady.complete();
        await releaseSecond.future;
      });
      await Future.wait([firstReady.future, secondReady.future]);

      releaseFirst.complete();
      await first;
      expect(table.contains(firstHandle), isFalse);
      expect(table.contains(secondHandle), isTrue);

      releaseSecond.complete();
      await second;
      expect(table.contains(secondHandle), isFalse);
      expect(table.activeCount, 0);
    });

    test('prevents transferring parents with live child handles', () {
      final table = WASIComponentResourceTable();
      final parentType = table.defineType<String>('parent');
      final childType = table.defineType<String>('child');
      final parent = table.insert<String>(parentType, 'parent');
      final child = table.insert<String>(childType, 'child');
      table.attachChild(parent, child);

      expect(() => table.drop<String>(parentType, parent), throwsStateError);
      expect(() => table.take<String>(parentType, parent), throwsStateError);

      expect(table.take<String>(childType, child), 'child');
      expect(table.take<String>(parentType, parent), 'parent');
      expect(table.activeCount, 0);
    });

    test('transfers a parent while detaching direct children', () {
      final table = WASIComponentResourceTable();
      final parentType = table.defineType<String>('parent');
      final childType = table.defineType<String>('child');
      final grandchildType = table.defineType<String>('grandchild');
      final parent = table.insert<String>(parentType, 'parent');
      final child = table.insert<String>(childType, 'child');
      final grandchild = table.insert<String>(grandchildType, 'grandchild');
      table.attachChild(parent, child);
      table.attachChild(child, grandchild);

      expect(table.takeDetachingChildren<String>(parentType, parent), 'parent');
      expect(table.get<String>(childType, child), 'child');
      expect(table.get<String>(grandchildType, grandchild), 'grandchild');
      expect(() => table.drop<String>(childType, child), throwsStateError);

      table.drop<String>(grandchildType, grandchild);
      table.drop<String>(childType, child);
      expect(table.activeCount, 0);
    });

    test(
      'takeDetachingChildren preserves borrow and scope protection',
      () async {
        final table = WASIComponentResourceTable();
        final parentType = table.defineType<String>('parent');
        final childType = table.defineType<String>('child');
        final parent = table.insert<String>(parentType, 'parent');
        final child = table.insert<String>(childType, 'child');
        table.attachChild(parent, child);

        table.borrow<String, void>(parentType, parent, (_) {
          expect(
            () => table.takeDetachingChildren<String>(parentType, parent),
            throwsStateError,
          );
        });
        expect(table.contains(parent), isTrue);
        expect(table.contains(child), isTrue);
        table.drop<String>(childType, child);
        table.drop<String>(parentType, parent);

        final ready = Completer<void>();
        final release = Completer<void>();
        late int scopedParent;
        late int scopedChild;
        final scoped = table.runScoped<void>(() async {
          scopedParent = table.insert<String>(parentType, 'scoped-parent');
          scopedChild = table.insert<String>(childType, 'scoped-child');
          table.attachChild(scopedParent, scopedChild);
          ready.complete();
          await release.future;
        });
        await ready.future;
        await table.runScoped<void>(() async {
          expect(
            () => table.takeDetachingChildren<String>(parentType, scopedParent),
            throwsStateError,
          );
        });
        release.complete();
        await scoped;
        expect(table.activeCount, 0);
      },
    );

    test('rejects ambiguous named resource drops', () {
      final table = WASIComponentResourceTable();
      final firstType = table.defineType<String>('resource');
      final secondType = table.defineType<String>('resource');
      final first = table.insert<String>(firstType, 'first');
      final second = table.insert<String>(secondType, 'second');

      expect(() => table.dropNamed('resource', first), throwsStateError);
      expect(() => table.dropNamed('resource', second), throwsStateError);

      table.drop<String>(secondType, second);
      table.dropNamed('resource', first);
      expect(table.activeCount, 0);
    });

    test('keeps hot reused handles in the canonical u32 range', () {
      final table = WASIComponentResourceTable();
      final streamType = table.defineType<int>('stream');
      final staleHandles = <int>[];

      for (var i = 0; i < 128; i++) {
        final handle = table.insert<int>(streamType, i);

        expect(handle, inInclusiveRange(1, 0xffffffff));
        expect(table.get<int>(streamType, handle), i);

        table.drop<int>(streamType, handle);
        staleHandles.add(handle);
      }

      for (final handle in staleHandles) {
        expect(table.contains(handle), isFalse);
        expect(() => table.get<int>(streamType, handle), throwsStateError);
      }
      expect(table.activeCount, 0);
    });

    test('supports canonical resource new, rep, and drop operations', () {
      final table = WASIComponentResourceTable();
      final dropped = <int>[];
      final descriptorType = table.defineType<int>(
        'descriptor',
        onDrop: dropped.add,
      );

      final handle = table.resourceNew<int>(descriptorType, 33);

      expect(table.resourceRep<int>(descriptorType, handle), 33);
      table.resourceDrop<int>(descriptorType, handle);
      expect(dropped, [33]);
      expect(
        () => table.resourceRep<int>(descriptorType, handle),
        throwsStateError,
      );
      expect(
        () => table.resourceDrop<int>(descriptorType, handle),
        throwsStateError,
      );
    });

    test('prevents dropping borrowed resources', () {
      final table = WASIComponentResourceTable();
      final socketType = table.defineType<String>('socket');
      final handle = table.insert<String>(socketType, 'socket');

      table.borrow<String, void>(socketType, handle, (resource) {
        expect(resource, 'socket');
        expect(() => table.drop<String>(socketType, handle), throwsStateError);
      });

      table.drop<String>(socketType, handle);
      expect(table.activeCount, 0);
    });

    test('prevents taking borrowed resources', () {
      final table = WASIComponentResourceTable();
      final socketType = table.defineType<String>('socket');
      final handle = table.insert<String>(socketType, 'socket');

      table.borrow<String, void>(socketType, handle, (resource) {
        expect(resource, 'socket');
        expect(() => table.take<String>(socketType, handle), throwsStateError);
      });

      expect(table.take<String>(socketType, handle), 'socket');
      expect(table.activeCount, 0);
    });

    test('keeps canonical borrow aliases non-owning and exact-once', () async {
      final table = WASIComponentResourceTable();
      final dropped = <String>[];
      final resourceType = table.defineType<String>(
        'resource',
        onDrop: dropped.add,
      );
      final scope = _BorrowScope();
      final owned = table.insert<String>(resourceType, 'owned');
      final borrowed = table.insertBorrowHandle(owned, scope);

      expect(scope.active, 1);
      expect(table.get<String>(resourceType, borrowed), 'owned');
      expect(table.resourceRep<String>(resourceType, borrowed), 'owned');
      expect(() => table.drop<String>(resourceType, owned), throwsStateError);
      expect(() => table.take<String>(resourceType, owned), throwsStateError);
      expect(
        () => table.take<String>(resourceType, borrowed),
        throwsStateError,
      );
      expect(
        () => table.takeDetachingChildren<String>(resourceType, borrowed),
        throwsStateError,
      );

      table.borrow<String, void>(resourceType, borrowed, (resource) {
        expect(resource, 'owned');
        expect(
          () => table.drop<String>(resourceType, borrowed),
          throwsStateError,
        );
      });

      table.drop<String>(resourceType, borrowed);
      expect(scope.active, 0);
      expect(scope.released, 1);
      expect(dropped, isEmpty);
      expect(
        () => table.drop<String>(resourceType, borrowed),
        throwsStateError,
      );
      expect(scope.released, 1);

      table.drop<String>(resourceType, owned);
      expect(dropped, ['owned']);

      final cleanupScope = _BorrowScope();
      await table.runScoped<void>(() async {
        final scoped = table.insert<String>(resourceType, 'scoped');
        table.insertBorrowHandle(scoped, cleanupScope);
      });
      expect(cleanupScope.active, 0);
      expect(cleanupScope.released, 1);
      expect(dropped, ['owned', 'scoped']);
      expect(table.activeCount, 0);
    });

    test('releases borrows when callbacks throw', () {
      final table = WASIComponentResourceTable();
      final fileType = table.defineType<String>('file');
      final handle = table.insert<String>(fileType, 'file');

      expect(
        () => table.borrow<String, void>(fileType, handle, (_) {
          throw StateError('failed');
        }),
        throwsStateError,
      );

      table.drop<String>(fileType, handle);
      expect(table.activeCount, 0);
    });

    test('prevents dropping asynchronously borrowed resources', () async {
      final table = WASIComponentResourceTable();
      final fileType = table.defineType<String>('file');
      final handle = table.insert<String>(fileType, 'file');
      final completer = Completer<String>();

      final borrowed = table.borrowAsync<String, String>(fileType, handle, (
        resource,
      ) {
        expect(resource, 'file');
        return completer.future;
      });
      await Future<void>.delayed(Duration.zero);

      expect(() => table.drop<String>(fileType, handle), throwsStateError);

      completer.complete('done');

      await expectLater(borrowed, completion('done'));
      table.drop<String>(fileType, handle);
      expect(table.activeCount, 0);
    });
  });
}

final class _BorrowScope implements WASIComponentCanonicalBorrowScope {
  int active = 0;
  int released = 0;

  @override
  void addBorrow() {
    active++;
  }

  @override
  void releaseBorrow() {
    if (active == 0) {
      throw StateError('No canonical borrow to release.');
    }
    active--;
    released++;
  }
}
