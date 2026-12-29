import 'package:test/test.dart';
import 'package:wasd/wasd.dart';

import 'support/fixture.dart';

void main() {
  for (final version in ['0.3.0', '0.3.1', '0.3.2']) {
    Future<WasmComponent> load(String name) async => WasmComponent.decode(
      await readFixture('test/fixtures/wasi_preview3/$name-$version.wasm'),
    );

    test('Preview3 $version complete command calls five packages', () async {
      final guest = await load('cli');
      final host = WASI.preview3(args: ['app']);
      addTearDown(host.close);
      final baseline = host.componentHost.table.activeCount;
      final result = await WASIPreview3CommandRunner(host).run(guest);
      expect(result.exitCode, 0);
      expect(host.componentHost.table.activeCount, baseline);
    });

    test(
      'Preview3 $version service isolates overlapping requests and releases resources',
      () async {
        final guest = await load('http');
        final host = WASI.preview3();
        addTearDown(host.close);
        final runner = WASIPreview3ServiceRunner(host);
        addTearDown(runner.dispose);
        final baseline = host.componentHost.table.activeCount;
        var dropped = 0;
        Future<WASIPreview3HttpResponse> send(int call) async {
          final result = await runner.handle(
            guest,
            WASIPreview3HttpRequest.noTrailers(
              headers: WASIPreview3HttpFields(
                entries: [
                  WASIPreview3HttpFieldEntry('x-test', [call]),
                ],
              ),
              onDrop: () => dropped++,
            ),
          );
          expect(result.isOk, isTrue);
          return result.value!;
        }

        // Share initialization. Cancel the second response first, then reuse
        // the instance while the first transmission is still outstanding.
        final responses = await Future.wait([send(1), send(2)]);
        expect(responses[1].headers.values('x-test'), [
          [2],
        ]);
        await responses[1].cancel();
        final third = await send(3);
        for (final (response, id) in [(third, 3), (responses[0], 1)]) {
          expect(response.statusCode, 204);
          expect(response.headers.values('x-test'), [
            [id],
          ]);
          await response.completeTransmission(
            const WASIPreview3HttpResult<void>.ok(null),
          );
        }
        await runner.settle();
        expect(dropped, 3);
        expect(host.componentHost.table.activeCount, baseline);
      },
    );
  }
}
