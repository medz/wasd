import 'dart:convert';

import 'package:test/test.dart';
import 'package:wasd/component.dart';
import 'package:wasd/wasm.dart';

void main() {
  test('Core links preserve guest call depth and tail calls', () async {
    // The consumer calls the provider normally or with return_call. The
    // provider makes one more non-tail call to a local function returning 42.
    final component = Component.decode(
      base64Decode(
        'AGFzbQ0AAQABKwBhc20BAAAAAQUBYAABfwMDAgAABwgBBHJlYWQAAQoLAgQAQSoL'
        'BAAQAAsCBAEAAAABPgBhc20BAAAAAQUBYAABfwIKAQFtBHJlYWQAAAMDAgAABw8C'
        'BGNhbGwAAQR0YWlsAAIKCwIEABAACwQAEgALAggBAAEBAW0SAAcFAUAAAHkGCgEA'
        'AAEBBGNhbGwIBgEAAAAAAAcFAUAAAHkGCgEAAAEBBHRhaWwIBgEAAAEAAQsTAgAE'
        'Y2FsbAEAAAAEdGFpbAEBAA==',
      ),
    );
    final runtime = ComponentRuntime(
      component: component,
      store: WasmStore(maxCallDepth: 1),
    );
    addTearDown(runtime.dispose);
    expect(await runtime.invokeExport('tail', const []), 42);
    await expectLater(
      runtime.invokeExport('call', const []),
      throwsA(isA<WasmLimitError>()),
    );
  });

  test('generic Component runtime calls an async host through Core', () async {
    // source: func() -> u32, lowered to Core, incremented, and lifted.
    final bytes = base64Decode(
      'AGFzbQ0AAQAHBQFAAAB5CgsBAAZzb3VyY2UBAAgFAQEAAAABOQBhc20BAAAAAQUB'
      'YAABfwIPAQRob3N0BnNvdXJjZQAAAwIBAAcIAQRjYWxsAAEKCQEHABAAQQFqCwIW'
      'AgEBBnNvdXJjZQAAAAABBGhvc3QSAAcFAUAAAHkGCgEAAAEBBGNhbGwIBgEAAAEA'
      'AQsKAQAEY2FsbAEBAA==',
    );
    final store = WasmStore(fuel: 4);
    final table = ComponentResourceTable(maxHandles: 1);
    final host = ComponentHost(table: table);
    expect(host.table, same(table));
    final component = Component.decode(bytes);
    expect(component.coreModuleCount, 1);
    final Module module = component.coreModuleAt(0);
    expect(Module.exports(module).single.name, 'call');
    final runtime = ComponentRuntime(
      host: host,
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
    expect(table.activeCount, 0);
  });

  test('binary constructor and static method bind independently', () async {
    // The demo instance exports an abstract token and two functions.
    // There is no outer type alias through which to register the resource.
    final component = Component.decode(
      base64Decode(
        'AGFzbQ0AAQAHTwFCBgQABXRva2VuAwEBaQABQAAAAQQAEltjb25zdHJ1Y3Rvcl10b2'
        'tlbgECAUAAAHkEABlbc3RhdGljXXRva2VuLmNvbnN0cnVjdG9yAQMKCQEABGRlbW8F'
        'AAsJAQADYXBpBQAA',
      ),
    );
    final host = ComponentHost();
    final token = host.table.defineType<int>('debug label');
    final runtime = ComponentRuntime(
      component: component,
      host: host,
      resources: {'demo.token': token},
      imports: {
        'demo.[constructor]token': (_) => host.table.insert(token, 41),
        'demo.token.constructor': (_) => 42,
      },
    );
    addTearDown(runtime.dispose);
    final handle =
        await runtime.invokeExport('[constructor]token', [], interface: 'api')
            as int;
    expect(host.table.get(token, handle), 41);
    host.table.drop(token, handle);
    expect(
      await runtime.invokeExport(
        '[static]token.constructor',
        [],
        interface: 'api',
      ),
      42,
    );
  });
}
