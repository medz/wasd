import 'dart:convert';

import 'package:test/test.dart';
import 'package:wasd/component.dart';
import 'package:wasd/wasm.dart';

void main() {
  test('generic Component runtime calls an async host through Core', () async {
    // source: func() -> u32, lowered to Core, incremented, and lifted.
    final bytes = base64Decode(
      'AGFzbQ0AAQAHBQFAAAB5CgsBAAZzb3VyY2UBAAgFAQEAAAABOQBhc20BAAAAAQUB'
      'YAABfwIPAQRob3N0BnNvdXJjZQAAAwIBAAcIAQRjYWxsAAEKCQEHABAAQQFqCwIW'
      'AgEBBnNvdXJjZQAAAAABBGhvc3QSAAcFAUAAAHkGCgEAAAEBBGNhbGwIBgEAAAEA'
      'AQsKAQAEY2FsbAEBAA==',
    );
    final store = WasmStore(fuel: 4);
    final component = Component.decode(bytes);
    expect(component.coreModuleCount, 1);
    final Module module = component.coreModuleAt(0);
    expect(Module.exports(module).single.name, 'call');
    final runtime = ComponentRuntime(
      store: store,
      component: component,
      imports: {'source': (_) async => 41},
    );
    try {
      expect(await runtime.invokeExport('call', const []), 42);
      await runtime.settle();
      expect(store.remainingFuel, 0);
    } finally {
      await runtime.dispose();
    }
  });
}
