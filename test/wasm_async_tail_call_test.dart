@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/features.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/imports.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/instance.dart';
import 'package:wasd/src/wasm/backend/native/interpreter/vm.dart';

void main() {
  test('tail recursion reuses the frame before suspending in a host', () async {
    // run(n) returns run(n - 1) via return_call, or h.f() at zero.
    var calls = 0;
    final instance = WasmInstance.fromBytes(
      base64Decode(
        'AGFzbQEAAAABCgJgAAF/YAF/AX8CBwEBaAFmAAADAgEBBwcBA3J1bgABChIBEAAgAARAIABBAWsSAQsQAAs=',
      ),
      imports: WasmImports(
        asyncFunctions: {WasmImports.key('h', 'f'): (_) async => ++calls},
      ),
    );
    expect(await instance.invokeAsync('run', [10000]), 1);
  });

  test('async tail calls discard the caller exception handlers', () async {
    final instance = WasmInstance.fromBytes(
      File('test/fixtures/async_tail_call.wasm').readAsBytesSync(),
      features: const WasmFeatureSet(exceptionHandling: true, gc: true),
    );
    expect(await instance.invokeAsyncForced('call'), 99);
    for (final name in ['tail', 'tail-ref', 'tail-indirect']) {
      await expectLater(
        instance.invokeAsyncForced(name),
        throwsA(isA<WasmGuestException>()),
        reason: '$name must not return the caller catch result',
      );
    }
  });
}
