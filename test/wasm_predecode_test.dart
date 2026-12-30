import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/instance.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/module.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/opcode.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/predecode.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/validator.dart';

void main() {
  test('compiled frames only allocate referenced local slots', () async {
    // An i32 parameter followed by 65536 i32, zero f64, one i64 and one i32.
    // The body uses the last slot of each nonempty group, out of order.
    final compiled = WasmValidator.validateModule(
      WasmModule.decode(
        base64Decode(
          'AGFzbQEAAAABBgFgAX8BfwMCAQAHBwEDcnVuAAAKKgEoBICABH8AfAF+AX8gACGCgARBCyKAgAQggoAEaiCAgARqIIGABKdqCw==',
        ),
      ),
    );
    expect(compiled.functions.single.localZeroValues, hasLength(3));
    final instance = WasmInstance.fromValidated(compiled);
    final other = WasmInstance.fromValidated(compiled);
    expect(instance.functions.single, same(other.functions.single));
    expect(
      instance.exportedFunctionReference('run'),
      isNot(same(other.exportedFunctionReference('run'))),
    );
    expect(instance.invoke('run', [20]), 42);
    expect(await instance.invokeAsync('run', [1]), 23);
  });

  group('WasmPredecoder', () {
    test('reuses pure no-immediate instruction objects', () {
      final decoded = WasmPredecoder.decode(
        WasmCodeBody(
          locals: const <WasmLocalDecl>[],
          instructions: Uint8List.fromList(const <int>[
            Opcodes.i32Add,
            Opcodes.i32Add,
            Opcodes.i32Const,
            1,
            Opcodes.i32Const,
            1,
            Opcodes.end,
          ]),
        ),
        const <WasmFunctionType>[],
      );

      expect(identical(decoded[0], decoded[1]), true);
      expect(identical(decoded[2], decoded[3]), false);
      expect(decoded[2].constant!.asI32(), 1);
      expect(decoded[3].constant!.asI32(), 1);
    });

    test('reuses safe small-immediate instruction objects only', () {
      final decoded = WasmPredecoder.decode(
        WasmCodeBody(
          locals: const <WasmLocalDecl>[],
          instructions: Uint8List.fromList(const <int>[
            Opcodes.localGet,
            0,
            Opcodes.localGet,
            0,
            Opcodes.localGet,
            1,
            Opcodes.call,
            0,
            Opcodes.call,
            0,
            Opcodes.end,
          ]),
        ),
        const <WasmFunctionType>[],
      );

      expect(identical(decoded[0], decoded[1]), true);
      expect(identical(decoded[0], decoded[2]), false);
      expect(identical(decoded[3], decoded[4]), false);
      expect(decoded[3].immediate, 0);
      expect(decoded[4].immediate, 0);
    });

    test('reuses type-indexed block signature lists', () {
      final functionType = WasmFunctionType(
        params: const <WasmValueType>[WasmValueType.i32],
        results: const <WasmValueType>[WasmValueType.i64],
        paramTypeSignatures: const <String>['7f'],
        resultTypeSignatures: const <String>['7e'],
        kind: WasmCompositeTypeKind.function,
      );

      final decoded = WasmPredecoder.decode(
        WasmCodeBody(
          locals: const <WasmLocalDecl>[],
          instructions: Uint8List.fromList(const <int>[
            Opcodes.block,
            0x00,
            Opcodes.end,
            Opcodes.end,
          ]),
        ),
        <WasmFunctionType>[functionType],
      );

      expect(
        identical(
          decoded[0].blockParameterTypeSignatures,
          functionType.paramTypeSignatures,
        ),
        true,
      );
      expect(
        identical(
          decoded[0].resultTypeSignatures,
          functionType.resultTypeSignatures,
        ),
        true,
      );
    });
  });
}
