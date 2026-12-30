import 'dart:async';

import 'package:test/test.dart';
import 'package:wasd/src/component/context.dart';
import 'package:wasd/src/component/model.dart';

void main() {
  group('ComponentContextHost', () {
    test('gets zero-initialized slots and sets i32 bit patterns', () {
      final host = ComponentContextHost();
      final get0 = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextGet,
          contextIndex: 0,
        ),
      );
      final set0 = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextSet,
          contextIndex: 0,
        ),
      );
      final get1 = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextGet,
          contextIndex: 1,
        ),
      );

      expect(get0.contextGet(), 0);
      expect(get1.contextGet(), 0);

      set0.contextSet(0xffffffff);

      expect(get0.contextGet(), 0xffffffff);
      expect(get1.contextGet(), 0);
    });

    test('invokes context programs by canonical definition order', () {
      final host = ComponentContextHost();
      final program = ComponentCanonicalContextProgram(
        operations: [
          host.bindCanonicalDefinition(
            const ComponentCanonicalDefinition(
              kind: ComponentCanonicalKind.contextSet,
              contextIndex: 0,
            ),
          ),
          host.bindCanonicalDefinition(
            const ComponentCanonicalDefinition(
              kind: ComponentCanonicalKind.contextGet,
              contextIndex: 0,
            ),
          ),
        ],
      );

      expect(program.invoke(0, <Object?>[1234]), isNull);
      expect(program.invoke(1, const <Object?>[]), 1234);
    });

    test('scopes current context synchronously and asynchronously', () async {
      final host = ComponentContextHost();
      final outerSet = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextSet,
          contextIndex: 0,
        ),
      );
      final outerGet = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextGet,
          contextIndex: 0,
        ),
      );
      final nested = ComponentContext(name: 'nested', initialSlots: [77]);

      outerSet.contextSet(11);

      expect(
        host.runWithContext(nested, () {
          expect(outerGet.contextGet(), 77);
          outerSet.contextSet(88);
          return outerGet.contextGet();
        }),
        88,
      );
      expect(nested.get(0), 88);
      expect(outerGet.contextGet(), 11);

      await expectLater(
        host.runWithContextAsync(nested, () async {
          await Future<void>.delayed(Duration.zero);
          return outerGet.contextGet();
        }),
        completion(88),
      );
      expect(outerGet.contextGet(), 11);
    });

    test('keeps overlapping async contexts isolated', () async {
      final host = ComponentContextHost();
      final contextGet = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextGet,
          contextIndex: 0,
        ),
      );
      final left = ComponentContext(name: 'left', initialSlots: [10]);
      final right = ComponentContext(name: 'right', initialSlots: [20]);
      final leftEntered = Completer<void>();
      final releaseLeft = Completer<void>();
      final rightEntered = Completer<void>();
      final releaseRight = Completer<void>();

      final leftResult = host.runWithContextAsync(left, () async {
        expect(contextGet.contextGet(), 10);
        leftEntered.complete();
        await releaseLeft.future;
        return contextGet.contextGet();
      });
      await leftEntered.future;

      final rightResult = host.runWithContextAsync(right, () async {
        expect(contextGet.contextGet(), 20);
        rightEntered.complete();
        await releaseRight.future;
        return contextGet.contextGet();
      });
      await rightEntered.future;

      try {
        releaseLeft.complete();
        expect(await leftResult, 10);
      } finally {
        if (!releaseRight.isCompleted) {
          releaseRight.complete();
        }
      }
      expect(await rightResult, 20);
      expect(contextGet.contextGet(), 0);
    });

    test('validates context indexes, values, and invocation arity', () {
      final host = ComponentContextHost();
      final set0 = host.bindCanonicalDefinition(
        const ComponentCanonicalDefinition(
          kind: ComponentCanonicalKind.contextSet,
          contextIndex: 0,
        ),
      );
      final program = ComponentCanonicalContextProgram(operations: [set0]);

      expect(() => set0.contextSet(-1), throwsRangeError);
      expect(() => set0.contextSet(0x100000000), throwsRangeError);
      expect(
        () => host.bindCanonicalDefinition(
          const ComponentCanonicalDefinition(
            kind: ComponentCanonicalKind.contextGet,
            contextIndex: componentContextSlotCount,
          ),
        ),
        throwsStateError,
      );
      expect(() => program.invoke(0, const <Object?>[]), throwsStateError);
      expect(() => program.invoke(0, <Object?>[-1]), throwsStateError);
      expect(() => program.invoke(9, const <Object?>[]), throwsStateError);
    });

    test('rejects non-context canonical definitions', () {
      final host = ComponentContextHost();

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
