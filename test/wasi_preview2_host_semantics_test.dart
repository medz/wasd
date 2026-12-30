import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/component.dart';
import 'package:wasd/wasi.dart';
import 'package:wasd/wasm.dart' show WasmLimitError;
import 'package:wasd/src/wasi/preview2/native/default_hosts_stub.dart'
    as portable;

import 'support/preview2_sockets.dart' as p2;

void main() {
  group('WASI 0.2.12 host semantics', () {
    test('portable filesystems reject requests for host preopens', () {
      for (final mutate in [false, true]) {
        expect(
          () => portable.createDefaultPreview2FilesystemHost(
            streamsHost: WASIPreview2StreamsHost(),
            preopens: mutate ? const {} : const {'/data': 'data'},
            canMutate: mutate,
          ),
          throwsUnsupportedError,
        );
      }
    });

    test('binds the Preview2 insecure-seed function name', () {
      const source = '''
package wasi-test:host;

world test {
  import wasi:random/insecure-seed@0.2.12;
}
''';
      final host = WASIPreview2ComponentHost();
      final program = host.bindWitWorld(
        WitDocument.parse(source),
        worldName: 'test',
      );

      final seed = program.invokeImport(
        'wasi:random/insecure-seed@0.2.12.insecure-seed',
        const <Object?>[],
      );

      expect(seed, isA<ComponentValueData>());
      expect((seed! as ComponentValueData).items, hasLength(2));
    });

    test('returns exactly the requested Preview2 random byte length', () {
      final imports = WASIPreview2ComponentHost().standardImports;
      final length = BigInt.from(65536);

      for (final name in <String>[
        'wasi:random/random@0.2.12.get-random-bytes',
        'wasi:random/insecure@0.2.12.get-insecure-random-bytes',
      ]) {
        final bytes = imports[name]!(<Object?>[length]);
        expect(bytes, isA<ComponentValueData>(), reason: name);
        expect(
          (bytes! as ComponentValueData).items,
          hasLength(length.toInt()),
          reason: name,
        );
      }
    });

    test('traps oversized Preview2 random requests before generation', () {
      final random = _CountingRandom();
      final imports = WASIPreview2ComponentHost(
        randomHost: WASIRandomHost(
          secureRandom: random,
          insecureRandom: random,
        ),
      ).standardImports;

      for (final name in <String>[
        'wasi:random/random@0.2.12.get-random-bytes',
        'wasi:random/insecure@0.2.12.get-insecure-random-bytes',
      ]) {
        expect(
          () => imports[name]!(<Object?>[BigInt.from(65537)]),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              contains('65536'),
            ),
          ),
          reason: name,
        );
      }
      expect(random.nextIntCalls, 0);
    });

    test('poll traps for an empty pollable list', () {
      final poll = WASIPreview2ComponentHost()
          .standardImports['wasi:io/poll@0.2.12.poll']!;

      expect(
        () => poll(<Object?>[p2.listValue(const <ComponentValueData>[])]),
        throwsStateError,
      );
    });

    group('stable stream operations', () {
      late WASIPreview2StreamsHost streams;
      late Map<String, WitAdapterCallback> imports;
      late int baselineResources;

      setUp(() {
        final host = WASIPreview2ComponentHost();
        streams = host.streamsHost;
        imports = host.standardImports;
        baselineResources = streams.table.activeCount;
      });

      tearDown(() {
        expect(streams.table.activeCount, baselineResources);
      });

      Future<ComponentValueData> invoke(
        String name,
        List<Object?> args,
      ) async =>
          (await imports['wasi:io/streams@0.2.12.$name']!(args))!
              as ComponentValueData;

      void expectIoFailure(ComponentValueData result, String diagnostic) {
        expect(p2.resultError(result), 'last-operation-failed');
        final error = p2.resultHandle(result.associatedValue!);
        expect(
          imports['wasi:io/error@0.2.12.error.to-debug-string']!(<Object?>[
            error,
          ]),
          diagnostic,
        );
        streams.table.dropNamed('wasi:io/error@0.2.0.error', error);
      }

      test(
        'blocking writes enforce the WIT limit before calling the sink',
        () async {
          final handle = streams.insertOutputStream();
          for (final (method, argument) in [
            ('blocking-write-zeroes-and-flush', BigInt.from(4097)),
            (
              'blocking-write-and-flush',
              p2.listValue(List.filled(4097, p2.integer(0))),
            ),
          ]) {
            await expectLater(
              invoke('output-stream.$method', [handle, argument]),
              throwsStateError,
            );
          }
          expect(streams.outputStream(handle).bytes, isEmpty);
          expect(
            (await invoke('output-stream.blocking-write-zeroes-and-flush', [
              handle,
              BigInt.from(4096),
            ])).isOk,
            isTrue,
          );
          expect(streams.outputStream(handle).bytes, hasLength(4096));
          streams.table.dropNamed(
            'wasi:io/streams@0.2.0.output-stream',
            handle,
          );
        },
      );

      test(
        'blocking-skip waits and leaves unskipped bytes available',
        () async {
          final input = WASIPreview2InputStream();
          final handle = streams.insertInputStream(input);
          final pollable =
              imports['wasi:io/streams@0.2.12.input-stream.subscribe']!(
                    <Object?>[handle],
                  )!
                  as int;
          final ready = imports['wasi:io/poll@0.2.12.pollable.ready']!;
          var completed = false;
          final pending =
              invoke('input-stream.blocking-skip', <Object?>[
                handle,
                BigInt.two,
              ]).then((result) {
                completed = true;
                return result;
              });

          await Future<void>.delayed(Duration.zero);
          expect(completed, isFalse);
          expect(ready(<Object?>[pollable]), isFalse);

          input.append(<int>[10, 20, 30]);
          final skipped = await pending;
          expect(skipped.isOk, isTrue);
          expect(skipped.associatedValue!.integer, BigInt.two);
          expect(ready(<Object?>[pollable]), isTrue);
          final remaining = await invoke('input-stream.read', <Object?>[
            handle,
            BigInt.from(8),
          ]);
          expect(remaining.isOk, isTrue);
          expect(
            remaining.associatedValue!.items.map((item) => item.integer),
            <int>[30],
          );
          expect(ready(<Object?>[pollable]), isFalse);

          input.close();
          expect(
            p2.resultError(
              await invoke('input-stream.blocking-skip', <Object?>[
                handle,
                BigInt.one,
              ]),
            ),
            'closed',
          );
          expect(ready(<Object?>[pollable]), isTrue);
          streams.table.dropNamed('wasi:io/poll@0.2.0.pollable', pollable);
          streams.table.dropNamed('wasi:io/streams@0.2.0.input-stream', handle);
        },
      );

      for (final method in <String>['flush', 'blocking-flush']) {
        test(
          '$method preserves written bytes and reports terminal errors',
          () async {
            final output = WASIPreview2OutputStream(maxWriteSize: 2);
            final handle = streams.insertOutputStream(output);
            final permit = await invoke('output-stream.check-write', <Object?>[
              handle,
            ]);
            expect(permit.isOk, isTrue);
            expect(permit.associatedValue!.integer, BigInt.two);
            final written = await invoke('output-stream.write', <Object?>[
              handle,
              p2.listValue(<ComponentValueData>[p2.integer(5), p2.integer(8)]),
            ]);
            expect(written.isOk, isTrue);

            final flushed = await invoke('output-stream.$method', <Object?>[
              handle,
            ]);
            expect(flushed.isOk, isTrue);
            expect(flushed.associatedValue, isNull);
            expect(output.bytes, <int>[5, 8]);

            output.fail('sink failed');
            expectIoFailure(
              await invoke('output-stream.$method', <Object?>[handle]),
              'sink failed',
            );
            expect(
              p2.resultError(
                await invoke('output-stream.$method', <Object?>[handle]),
              ),
              'closed',
            );
            expect(output.bytes, <int>[5, 8]);
            streams.table.dropNamed(
              'wasi:io/streams@0.2.0.output-stream',
              handle,
            );
          },
        );
      }

      test(
        'blocking-write-zeroes-and-flush reaches the sink across write permits',
        () async {
          final sink = <int>[];
          final output = WASIPreview2OutputStream(
            maxWriteSize: 2,
            onWrite: (bytes) {
              sink.addAll(bytes);
              return null;
            },
          );
          final handle = streams.insertOutputStream(output);
          final written = await invoke(
            'output-stream.blocking-write-zeroes-and-flush',
            <Object?>[handle, BigInt.from(5)],
          );

          expect(written.isOk, isTrue);
          expect(written.associatedValue, isNull);
          expect(output.bytes, <int>[0, 0, 0, 0, 0]);
          expect(sink, <int>[0, 0, 0, 0, 0]);
          expect(
            (await invoke(
              'output-stream.blocking-write-zeroes-and-flush',
              <Object?>[handle, BigInt.zero],
            )).isOk,
            isTrue,
          );
          expect(sink, <int>[0, 0, 0, 0, 0]);
          streams.table.dropNamed(
            'wasi:io/streams@0.2.0.output-stream',
            handle,
          );
        },
      );

      test(
        'blocking-write-zeroes-and-flush returns an owned sink failure',
        () async {
          final output = WASIPreview2OutputStream(onWrite: (_) => 'disk full');
          final handle = streams.insertOutputStream(output);

          expectIoFailure(
            await invoke(
              'output-stream.blocking-write-zeroes-and-flush',
              <Object?>[handle, BigInt.from(3)],
            ),
            'disk full',
          );
          expect(output.bytes, isEmpty);
          expect(
            p2.resultError(
              await invoke(
                'output-stream.blocking-write-zeroes-and-flush',
                <Object?>[handle, BigInt.one],
              ),
            ),
            'closed',
          );
          streams.table.dropNamed(
            'wasi:io/streams@0.2.0.output-stream',
            handle,
          );
        },
      );

      test(
        'blocking-splice waits and transfers only the available write permit',
        () async {
          final input = WASIPreview2InputStream();
          final output = WASIPreview2OutputStream(maxWriteSize: 2);
          final inputHandle = streams.insertInputStream(input);
          final outputHandle = streams.insertOutputStream(output);
          var completed = false;
          final pending =
              invoke('output-stream.blocking-splice', <Object?>[
                outputHandle,
                inputHandle,
                BigInt.from(8),
              ]).then((result) {
                completed = true;
                return result;
              });

          await Future<void>.delayed(Duration.zero);
          expect(completed, isFalse);
          expect(output.bytes, isEmpty);
          input.append(<int>[21, 22, 23]);
          input.close();
          final first = await pending;
          expect(first.isOk, isTrue);
          expect(first.associatedValue!.integer, BigInt.two);
          expect(output.bytes, <int>[21, 22]);

          final remaining = await invoke(
            'output-stream.blocking-splice',
            <Object?>[outputHandle, inputHandle, BigInt.from(8)],
          );
          expect(remaining.isOk, isTrue);
          expect(remaining.associatedValue!.integer, BigInt.one);
          expect(output.bytes, <int>[21, 22, 23]);
          expect(
            p2.resultError(
              await invoke('output-stream.blocking-splice', <Object?>[
                outputHandle,
                inputHandle,
                BigInt.one,
              ]),
            ),
            'closed',
          );
          streams.table.dropNamed(
            'wasi:io/streams@0.2.0.input-stream',
            inputHandle,
          );
          streams.table.dropNamed(
            'wasi:io/streams@0.2.0.output-stream',
            outputHandle,
          );
        },
      );

      for (final method in <String>[
        'input-stream.blocking-skip',
        'output-stream.blocking-splice',
      ]) {
        test(
          '$method wakes on failure and returns its owned I/O error',
          () async {
            final input = WASIPreview2InputStream();
            final inputHandle = streams.insertInputStream(input);
            final isSplice = method == 'output-stream.blocking-splice';
            final outputHandle = isSplice ? streams.insertOutputStream() : null;
            final args = <Object?>[?outputHandle, inputHandle, BigInt.one];
            final pending = invoke(method, args);

            input.fail('source failed');
            expectIoFailure(await pending, 'source failed');
            expect(p2.resultError(await invoke(method, args)), 'closed');
            streams.table.dropNamed(
              'wasi:io/streams@0.2.0.input-stream',
              inputHandle,
            );
            if (outputHandle != null) {
              expect(streams.outputStream(outputHandle).bytes, isEmpty);
              streams.table.dropNamed(
                'wasi:io/streams@0.2.0.output-stream',
                outputHandle,
              );
            }
          },
        );
      }
    });

    test('DNS lookup remains non-blocking while an async resolver runs', () async {
      final resolved = Completer<Iterable<WASIIpAddress>>();
      final sockets = WASIPreview2SocketsHost(
        resolveAddresses: (_) => resolved.future,
      );
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final stream = p2.resultHandle(
        imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses']!(
              <Object?>[network, 'example.test'],
            )!
            as ComponentValueData,
      );
      final pollable =
          imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.subscribe']!(
                <Object?>[stream],
              )!
              as int;

      expect(
        p2.resultError(
          imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address']!(
                <Object?>[stream],
              )!
              as ComponentValueData,
        ),
        'would-block',
      );
      expect(
        sockets.pollHost.imports['wasi:io/poll@0.2.0.pollable.ready']!(
          <Object?>[pollable],
        ),
        isFalse,
      );

      resolved.complete(<WASIIpAddress>[WASIIpAddress.ipv4(192, 0, 2, 1)]);
      await Future<void>.delayed(Duration.zero);

      expect(
        sockets.pollHost.imports['wasi:io/poll@0.2.0.pollable.ready']!(
          <Object?>[pollable],
        ),
        isTrue,
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address']!(
                <Object?>[stream],
              )!
              as ComponentValueData,
        ),
        isNull,
      );
    });

    test('DNS parses IP literals without calling the configured resolver', () {
      var resolverCalls = 0;
      final sockets = WASIPreview2SocketsHost(
        resolveAddresses: (_) {
          resolverCalls++;
          throw StateError('IP literals must not reach the resolver');
        },
      );
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;

      for (final (name, family) in <(String, String)>[
        ('192.0.2.1', 'ipv4'),
        ('2001:db8::1', 'ipv6'),
        ('::192.0.2.1', 'ipv6'),
      ]) {
        final resolved =
            imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses']!(
                  <Object?>[network, name],
                )!
                as ComponentValueData;
        expect(p2.resultError(resolved), isNull, reason: name);
        final next =
            imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address']!(
                  <Object?>[p2.resultHandle(resolved)],
                )!
                as ComponentValueData;
        expect(p2.resultError(next), isNull, reason: name);
        expect(next.associatedValue!.isSome, isTrue, reason: name);
        expect(next.associatedValue!.associatedValue!.label, family);
      }

      final mapped =
          imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses']!(
                <Object?>[network, '::ffff:192.0.2.1'],
              )!
              as ComponentValueData;
      expect(p2.resultError(mapped), isNull);
      expect(
        p2.resultError(
          imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address']!(
                <Object?>[p2.resultHandle(mapped)],
              )!
              as ComponentValueData,
        ),
        'name-unresolvable',
      );

      expect(resolverCalls, 0);
    });

    test('DNS rejects malformed names before calling the resolver', () {
      var resolverCalls = 0;
      final sockets = WASIPreview2SocketsHost(
        resolveAddresses: (_) {
          resolverCalls++;
          return const <WASIIpAddress>[];
        },
      );
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;

      for (final name in <String>[
        '',
        'bad\u0000name',
        'bad name',
        'bad..name',
        '-bad.example',
        'bad-.example',
        '2001:::1',
        '192.0.2.1::',
        '999.0.0.1',
        '😀.example',
        '€.example',
        'bad\u200d.example',
        'e\u0301.example',
        'مثالa.example',
        'xn--.example',
        'xn--a.example',
        '${List<String>.filled(64, 'a').join()}.example',
      ]) {
        final result =
            imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses']!(
                  <Object?>[network, name],
                )!
                as ComponentValueData;
        expect(p2.resultError(result), 'invalid-argument', reason: name);
      }

      expect(resolverCalls, 0);
    });

    test('DNS passes normalized IDNA ASCII names to the resolver', () {
      final resolvedNames = <String>[];
      final sockets = WASIPreview2SocketsHost(
        resolveAddresses: (name) {
          resolvedNames.add(name);
          return <WASIIpAddress>[WASIIpAddress.ipv4(192, 0, 2, 1)];
        },
      );
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;

      for (final name in <String>[
        '例子.测试',
        '例子。测试',
        '例子．测试',
        '例子｡测试',
        'BÜCHER.Example',
        'mañana.com',
        'مثال.إختبار',
        'مِثال.إختبار',
        'דוגמה.ישראל',
        'παράδειγμα.δοκιμή',
        'xn--bcher-kva.example',
        'ExAmPle.COM.',
        '123',
      ]) {
        final result =
            imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses']!(
                  <Object?>[network, name],
                )!
                as ComponentValueData;
        expect(p2.resultError(result), isNull, reason: name);
      }

      expect(resolvedNames, <String>[
        'xn--fsqu00a.xn--0zwm56d',
        'xn--fsqu00a.xn--0zwm56d',
        'xn--fsqu00a.xn--0zwm56d',
        'xn--fsqu00a.xn--0zwm56d',
        'xn--bcher-kva.example',
        'xn--maana-pta.com',
        'xn--mgbh0fb.xn--kgbechtv',
        'xn--mgbh0fb9c.xn--kgbechtv',
        'xn--6dbbec0c.xn--4dbrk0ce',
        'xn--hxajbheg2az3al.xn--jxalpdlp',
        'xn--bcher-kva.example',
        'example.com.',
        '123',
      ]);
    });

    test('DNS filters IPv4-mapped IPv6 resolver results', () {
      final sockets = WASIPreview2SocketsHost(
        resolveAddresses: (_) => <WASIIpAddress>[
          WASIIpAddress.ipv6(0, 0, 0, 0, 0, 0xffff, 0xc000, 0x0201),
          WASIIpAddress.ipv4(192, 0, 2, 2),
        ],
      );
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final resolved =
          imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses']!(
                <Object?>[network, 'example.test'],
              )!
              as ComponentValueData;
      final stream = p2.resultHandle(resolved);

      final first =
          imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address']!(
                <Object?>[stream],
              )!
              as ComponentValueData;
      expect(p2.resultError(first), isNull);
      expect(first.associatedValue!.associatedValue!.label, 'ipv4');
      final exhausted =
          imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address']!(
                <Object?>[stream],
              )!
              as ComponentValueData;
      expect(p2.resultError(exhausted), isNull);
      expect(exhausted.associatedValue!.isSome, isFalse);
    });

    test('DNS resolver failures preserve standardized error categories', () async {
      for (final errorCode in <String>[
        'name-unresolvable',
        'temporary-resolver-failure',
        'permanent-resolver-failure',
      ]) {
        final sockets = WASIPreview2SocketsHost(
          resolveAddresses: (_) => Future<Iterable<WASIIpAddress>>.error(
            WASIAddressResolverError(errorCode),
          ),
        );
        final imports = sockets.imports;
        final network =
            imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                  const <Object?>[],
                )!
                as int;
        final resolved =
            imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses']!(
                  <Object?>[network, 'example.test'],
                )!
                as ComponentValueData;
        final stream = p2.resultHandle(resolved);

        expect(
          p2.resultError(
            imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address']!(
                  <Object?>[stream],
                )!
                as ComponentValueData,
          ),
          'would-block',
        );
        await Future<void>.delayed(Duration.zero);
        expect(
          p2.resultError(
            imports['wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address']!(
                  <Object?>[stream],
                )!
                as ComponentValueData,
          ),
          errorCode,
        );
      }
    });

    test('failed TCP connect leaves the socket terminally closed', () {
      final sockets = WASIPreview2SocketsHost(
        backend: const _FailingSocketsBackend(),
      );
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final socket = p2.resultHandle(
        imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );

      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(<Object?>[
                socket,
                network,
                p2.ipv4SocketAddress(port: 9),
              ])!
              as ComponentValueData,
        ),
        isNull,
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-connect']!(
                <Object?>[socket],
              )!
              as ComponentValueData,
        ),
        'connection-refused',
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(<Object?>[
                socket,
                network,
                p2.ipv4SocketAddress(port: 9),
              ])!
              as ComponentValueData,
        ),
        'invalid-state',
      );
    });

    test('TCP sockets share repeated instance-network handles', () {
      final sockets = WASIPreview2SocketsHost(
        backend: _ClosableSocketsBackend(),
      );
      final imports = sockets.imports;
      final firstNetwork =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final secondNetwork =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final socket = p2.resultHandle(
        imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );

      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-bind']!(<Object?>[
                socket,
                0,
                p2.ipv4SocketAddress(port: 3000),
              ])!
              as ComponentValueData,
        ),
        'invalid-argument',
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-bind']!(<Object?>[
                socket,
                firstNetwork,
                p2.ipv4SocketAddress(port: 3000),
              ])!
              as ComponentValueData,
        ),
        isNull,
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-bind']!(<Object?>[
                socket,
              ])!
              as ComponentValueData,
        ),
        isNull,
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(<Object?>[
                socket,
                secondNetwork,
                p2.ipv4SocketAddress(port: 3001),
              ])!
              as ComponentValueData,
        ),
        isNull,
      );
    });

    test('a connection needs room for both streams before it is claimed', () {
      final backend = _ClosableSocketsBackend();
      final table = ComponentResourceTable(maxHandles: 3);
      final sockets = WASIPreview2SocketsHost(backend: backend, table: table);
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!([])
              as int;
      final socket = p2.resultHandle(
        imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!([
              p2.enumValue('ipv4', 0),
            ])
            as ComponentValueData,
      );
      imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!([
        socket,
        network,
        p2.ipv4SocketAddress(port: 8080),
      ]);
      expect(
        () => imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-connect']!([
          socket,
        ]),
        throwsA(isA<WasmLimitError>()),
      );
      expect(table.activeCount, 2);
      table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', socket);
      expect(backend.closeCount, 1);
      table.dropNamed('wasi:sockets/network@0.2.0.network', network);
      expect(table.activeCount, 0);
    });

    test(
      'TCP streams pace both directions and release each half exactly once',
      () async {
        final backend = _ClosableSocketsBackend();
        final sockets = WASIPreview2SocketsHost(backend: backend);
        final imports = sockets.imports;
        final network =
            imports['wasi:sockets/instance-network@0.2.0.instance-network']!([])
                as int;
        final socket = p2.resultHandle(
          imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!([
                p2.enumValue('ipv4', 0),
              ])
              as ComponentValueData,
        );
        ComponentValueData tcp(String name, [List<Object?> args = const []]) =>
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.$name']!([
                  socket,
                  ...args,
                ])
                as ComponentValueData;
        expect(
          tcp('start-connect', [
            network,
            p2.ipv4SocketAddress(port: 8080),
          ]).isOk,
          isTrue,
        );
        final (input, output) = p2.resultPair(tcp('finish-connect'));
        final connection = backend.connected;
        final streams = sockets.streamsHost;
        Future<ComponentValueData> call(
          String name,
          int stream, [
          Object? arg,
        ]) async =>
            (await streams.imports['wasi:io/streams@0.2.0.$name']!([
                  stream,
                  ?arg,
                ]))
                as ComponentValueData;

        var delivered = false;
        final read = connection
            .deliver(Uint8List.fromList([1, 2, 3]))
            .then((_) => delivered = true);
        expect(
          (await call(
            'input-stream.read',
            input,
            BigInt.one,
          )).associatedValue!.items.single.integer,
          1,
        );
        expect(delivered, isFalse);
        await call('input-stream.skip', input, BigInt.two);
        await read;
        expect(delivered, isTrue);

        final pending = connection.pendingWrite =
            Completer<WASISocketResult<void>>();
        final written = call(
          'output-stream.blocking-write-and-flush',
          output,
          p2.listValue([p2.integer(42)]),
        );
        expect(
          (await call(
            'output-stream.check-write',
            output,
          )).associatedValue!.integer,
          BigInt.zero,
        );
        expect(streams.outputStream(output).isWritable, isFalse);
        expect(connection.sent, [42]);
        pending.complete(const WASISocketResult.ok());
        expect((await written).isOk, isTrue);
        expect(streams.outputStream(output).isWritable, isTrue);
        for (final (label, index) in [
          ('receive', 0),
          ('send', 1),
          ('both', 2),
        ]) {
          expect(tcp('shutdown', [p2.enumValue(label, index)]).isOk, isTrue);
        }
        expect(connection.receiveStops, 1);
        expect(connection.sendStops, 1);
        expect(backend.closeCount, 0);
        sockets.table.dropNamed('wasi:io/streams@0.2.0.input-stream', input);
        sockets.table.dropNamed('wasi:io/streams@0.2.0.output-stream', output);
        sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', socket);
        expect(backend.closeCount, 1);
      },
    );

    test('a second UDP stream invalidates the previous stream pair', () {
      final sockets = WASIPreview2SocketsHost(
        backend: _ClosableSocketsBackend(),
      );
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final socket = p2.resultHandle(
        imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );
      imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
        socket,
        network,
        p2.ipv4SocketAddress(port: 8081),
      ]);
      imports['wasi:sockets/udp@0.2.0.udp-socket.finish-bind']!(<Object?>[
        socket,
      ]);
      final first = p2.resultPair(
        imports['wasi:sockets/udp@0.2.0.udp-socket.stream']!(<Object?>[
              socket,
              p2.some(p2.ipv4SocketAddress(port: 9000)),
            ])!
            as ComponentValueData,
      );
      final second = p2.resultPair(
        imports['wasi:sockets/udp@0.2.0.udp-socket.stream']!(<Object?>[
              socket,
              p2.none(),
            ])!
            as ComponentValueData,
      );

      expect(
        p2.resultError(
          imports['wasi:sockets/udp@0.2.0.incoming-datagram-stream.receive']!(
                <Object?>[first.$1, BigInt.one],
              )!
              as ComponentValueData,
        ),
        'invalid-state',
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.check-send']!(
                <Object?>[first.$2],
              )!
              as ComponentValueData,
        ),
        'invalid-state',
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.check-send']!(
                <Object?>[second.$2],
              )!
              as ComponentValueData,
        ),
        isNull,
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/udp@0.2.0.udp-socket.remote-address']!(
                <Object?>[socket],
              )!
              as ComponentValueData,
        ),
        'invalid-state',
      );
    });

    test('UDP send requires and consumes a check-send permit', () {
      final binding = _SemanticsUdpBinding(sendCapacity: BigInt.one);
      final sockets = WASIPreview2SocketsHost(
        backend: _ClosableSocketsBackend(udpBindingFactory: (_) => binding),
      );
      final imports = sockets.imports;
      final streams = _boundUdpStreams(
        sockets,
        p2.some(p2.ipv4SocketAddress(port: 9000)),
      );
      final send =
          imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.send']!;
      final checkSend =
          imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.check-send']!;
      final datagram = p2.outgoingDatagram(p2.none());

      expect(
        () => send(<Object?>[
          streams.$3,
          p2.listValue(<ComponentValueData>[datagram]),
        ]),
        throwsStateError,
      );

      checkSend(<Object?>[streams.$3]);
      expect(
        () => send(<Object?>[
          streams.$3,
          p2.listValue(<ComponentValueData>[datagram, datagram]),
        ]),
        throwsStateError,
      );

      checkSend(<Object?>[streams.$3]);
      expect(
        p2.resultError(
          send(<Object?>[
                streams.$3,
                p2.listValue(<ComponentValueData>[datagram]),
              ])!
              as ComponentValueData,
        ),
        isNull,
      );
      expect(
        () => send(<Object?>[
          streams.$3,
          p2.listValue(<ComponentValueData>[datagram]),
        ]),
        throwsStateError,
      );
    });

    test('UDP send validates connected and unconnected destinations', () {
      final binding = _SemanticsUdpBinding(sendCapacity: BigInt.one);
      final sockets = WASIPreview2SocketsHost(
        backend: _ClosableSocketsBackend(udpBindingFactory: (_) => binding),
      );
      final imports = sockets.imports;
      final connectedAddress = p2.ipv4SocketAddress(port: 9000);
      final connected = _boundUdpStreams(sockets, p2.some(connectedAddress));
      final send =
          imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.send']!;
      final checkSend =
          imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.check-send']!;

      checkSend(<Object?>[connected.$3]);
      expect(
        p2.resultError(
          send(<Object?>[
                connected.$3,
                p2.listValue(<ComponentValueData>[
                  p2.outgoingDatagram(
                    p2.some(p2.ipv4SocketAddress(port: 9001)),
                  ),
                ]),
              ])!
              as ComponentValueData,
        ),
        'invalid-argument',
      );

      checkSend(<Object?>[connected.$3]);
      expect(
        p2.resultError(
          send(<Object?>[
                connected.$3,
                p2.listValue(<ComponentValueData>[
                  p2.outgoingDatagram(p2.none()),
                ]),
              ])!
              as ComponentValueData,
        ),
        isNull,
      );
      expect(binding.sent.single.remoteAddress.port, 9000);

      final unconnected = _boundUdpStreams(sockets, p2.none());
      checkSend(<Object?>[unconnected.$3]);
      expect(
        p2.resultError(
          send(<Object?>[
                unconnected.$3,
                p2.listValue(<ComponentValueData>[
                  p2.outgoingDatagram(p2.none()),
                ]),
              ])!
              as ComponentValueData,
        ),
        'invalid-argument',
      );

      for (final invalidAddress in <ComponentValueData>[
        p2.ipv4SocketAddress(port: 0),
        p2.ipv4SocketAddress(port: 9002, a: 0, b: 0, c: 0, d: 0),
      ]) {
        checkSend(<Object?>[unconnected.$3]);
        expect(
          p2.resultError(
            send(<Object?>[
                  unconnected.$3,
                  p2.listValue(<ComponentValueData>[
                    p2.outgoingDatagram(p2.some(invalidAddress)),
                  ]),
                ])!
                as ComponentValueData,
          ),
          'invalid-argument',
        );
      }
    });

    test('UDP stream rejects an unusable remote address', () {
      final sockets = WASIPreview2SocketsHost(
        backend: _ClosableSocketsBackend(),
      );
      final imports = sockets.imports;
      final bound = _boundUdpStreams(sockets, p2.none());

      for (final invalidAddress in <ComponentValueData>[
        p2.ipv4SocketAddress(port: 0),
        p2.ipv4SocketAddress(port: 9000, a: 0, b: 0, c: 0, d: 0),
      ]) {
        expect(
          p2.resultError(
            imports['wasi:sockets/udp@0.2.0.udp-socket.stream']!(<Object?>[
                  bound.$1,
                  p2.some(invalidAddress),
                ])!
                as ComponentValueData,
          ),
          'invalid-argument',
        );
      }
    });

    test('UDP send reports progress before a later backend error', () {
      final binding = _SemanticsUdpBinding(
        sendCapacity: BigInt.from(2),
        failSendCall: 2,
      );
      final sockets = WASIPreview2SocketsHost(
        backend: _ClosableSocketsBackend(udpBindingFactory: (_) => binding),
      );
      final imports = sockets.imports;
      final streams = _boundUdpStreams(
        sockets,
        p2.some(p2.ipv4SocketAddress(port: 9000)),
      );
      imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.check-send']!(
        <Object?>[streams.$3],
      );

      final result =
          imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.send']!(
                <Object?>[
                  streams.$3,
                  p2.listValue(<ComponentValueData>[
                    p2.outgoingDatagram(p2.none(), data: const [1]),
                    p2.outgoingDatagram(p2.none(), data: const [2]),
                  ]),
                ],
              )!
              as ComponentValueData;

      expect(p2.resultError(result), isNull);
      expect(result.associatedValue!.integer, BigInt.one);
      expect(binding.sendCalls, 2);
    });

    test(
      'TCP connect rejects unusable remotes without starting backend I/O',
      () {
        final backend = _ClosableSocketsBackend();
        final sockets = WASIPreview2SocketsHost(backend: backend);
        final imports = sockets.imports;
        final network =
            imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                  const <Object?>[],
                )!
                as int;
        final socket = p2.resultHandle(
          imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
                <Object?>[p2.enumValue('ipv4', 0)],
              )!
              as ComponentValueData,
        );

        for (final invalidAddress in <ComponentValueData>[
          p2.ipv4SocketAddress(port: 0),
          p2.ipv4SocketAddress(port: 9000, a: 0, b: 0, c: 0, d: 0),
          p2.ipv4SocketAddress(port: 9000, a: 224, b: 0, c: 0, d: 1),
          p2.ipv4SocketAddress(port: 9000, a: 255, b: 255, c: 255, d: 255),
        ]) {
          expect(
            p2.resultError(
              imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(
                    <Object?>[socket, network, invalidAddress],
                  )!
                  as ComponentValueData,
            ),
            'invalid-argument',
          );
        }
        expect(backend.tcpConnectCount, 0);

        final ipv6Socket = p2.resultHandle(
          imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
                <Object?>[p2.enumValue('ipv6', 1)],
              )!
              as ComponentValueData,
        );
        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(
                  <Object?>[
                    ipv6Socket,
                    network,
                    p2.ipv6SocketAddress(
                      port: 9000,
                      f: 0xffff,
                      g: 0xc000,
                      h: 0x0201,
                    ),
                  ],
                )!
                as ComponentValueData,
          ),
          'invalid-argument',
        );
        expect(backend.tcpConnectCount, 0);
        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(
                  <Object?>[socket, network, p2.ipv4SocketAddress(port: 9000)],
                )!
                as ComponentValueData,
          ),
          isNull,
        );
        expect(backend.tcpConnectCount, 1);
      },
    );

    test(
      'TCP subscribe stays live across bind and listen state changes',
      () async {
        final bind = Completer<WASISocketResult<WASITcpBinding>>();
        final listen =
            Completer<WASISocketResult<WASITcpListener<WASITcpConnection>>>();
        final listener = _SemanticsTcpListener();
        final backend = _ClosableSocketsBackend(
          tcpBindFuture: bind.future,
          tcpListenFuture: listen.future,
        );
        final sockets = WASIPreview2SocketsHost(backend: backend);
        final imports = sockets.imports;
        final network =
            imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                  const <Object?>[],
                )!
                as int;
        final socket = p2.resultHandle(
          imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
                <Object?>[p2.enumValue('ipv4', 0)],
              )!
              as ComponentValueData,
        );
        final pollable =
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.subscribe']!(<Object?>[
                  socket,
                ])!
                as int;
        bool ready() =>
            sockets.pollHost.imports['wasi:io/poll@0.2.0.pollable.ready']!(
                  <Object?>[pollable],
                )!
                as bool;

        expect(ready(), isTrue);
        imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-bind']!(<Object?>[
          socket,
          network,
          p2.ipv4SocketAddress(port: 8080),
        ]);
        expect(ready(), isFalse);
        bind.complete(
          WASISocketResult<WASITcpBinding>.ok(
            p2.TestTcpBinding(
              WASIIpSocketAddress.ipv4(port: 8080, a: 127, b: 0, c: 0, d: 1),
            ),
          ),
        );
        await Future<void>.delayed(Duration.zero);
        expect(ready(), isTrue);
        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-bind']!(<Object?>[
                  socket,
                ])!
                as ComponentValueData,
          ),
          isNull,
        );

        imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-listen']!(<Object?>[
          socket,
        ]);
        expect(ready(), isFalse);
        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-listen']!(
                  <Object?>[socket],
                )!
                as ComponentValueData,
          ),
          'would-block',
        );
        expect(ready(), isFalse);
        listen.complete(
          WASISocketResult<WASITcpListener<WASITcpConnection>>.ok(listener),
        );
        await Future<void>.delayed(Duration.zero);
        expect(ready(), isTrue);
        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-listen']!(
                  <Object?>[socket],
                )!
                as ComponentValueData,
          ),
          isNull,
        );
        expect(ready(), isFalse);
        listener.ready = true;
        expect(ready(), isTrue);
      },
    );

    test('TCP finish-listen failure closes the socket', () async {
      final backend = _ClosableSocketsBackend(
        tcpListenFuture: Future.value(
          const WASISocketResult<WASITcpListener<WASITcpConnection>>.error(
            'address-in-use',
          ),
        ),
      );
      final sockets = WASIPreview2SocketsHost(backend: backend);
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final socket = p2.resultHandle(
        imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );
      final pollable =
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.subscribe']!(<Object?>[
                socket,
              ])!
              as int;
      imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-bind']!(<Object?>[
        socket,
        network,
        p2.ipv4SocketAddress(port: 8080),
      ]);
      imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-bind']!(<Object?>[
        socket,
      ]);
      imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-listen']!(<Object?>[
        socket,
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-listen']!(<Object?>[
                socket,
              ])!
              as ComponentValueData,
        ),
        'address-in-use',
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-listen']!(<Object?>[
                socket,
              ])!
              as ComponentValueData,
        ),
        'invalid-state',
      );
      expect(backend.tcpListenCount, 1);
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(<Object?>[
                socket,
                network,
                p2.ipv4SocketAddress(port: 9000),
              ])!
              as ComponentValueData,
        ),
        'invalid-state',
      );
      expect(backend.tcpConnectCount, 0);
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-listen']!(<Object?>[
                socket,
              ])!
              as ComponentValueData,
        ),
        'not-in-progress',
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.accept']!(<Object?>[
                socket,
              ])!
              as ComponentValueData,
        ),
        'invalid-state',
      );
      expect(
        sockets.pollHost.imports['wasi:io/poll@0.2.0.pollable.ready']!(
          <Object?>[pollable],
        ),
        isTrue,
      );
      expect(sockets.table.activeCount, 3);
      expect(
        () => sockets.table.dropNamed(
          'wasi:sockets/tcp@0.2.0.tcp-socket',
          socket,
        ),
        throwsStateError,
      );
      sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', pollable);
      sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', socket);
      sockets.table.dropNamed('wasi:sockets/network@0.2.0.network', network);
      expect(sockets.table.activeCount, 0);
      expect(backend.closeCount, 0);
    });

    test(
      'UDP subscribe stays live across bind and I/O state changes',
      () async {
        final bind = Completer<WASISocketResult<WASIUdpBinding>>();
        final binding = _SemanticsUdpBinding(
          sendCapacity: BigInt.one,
          sendReady: false,
        );
        final backend = _ClosableSocketsBackend(udpBindFuture: bind.future);
        final sockets = WASIPreview2SocketsHost(backend: backend);
        final imports = sockets.imports;
        final network =
            imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                  const <Object?>[],
                )!
                as int;
        final socket = p2.resultHandle(
          imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!(
                <Object?>[p2.enumValue('ipv4', 0)],
              )!
              as ComponentValueData,
        );
        final pollable =
            imports['wasi:sockets/udp@0.2.0.udp-socket.subscribe']!(<Object?>[
                  socket,
                ])!
                as int;
        bool ready() =>
            sockets.pollHost.imports['wasi:io/poll@0.2.0.pollable.ready']!(
                  <Object?>[pollable],
                )!
                as bool;

        expect(ready(), isTrue);
        imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
          socket,
          network,
          p2.ipv4SocketAddress(port: 8081),
        ]);
        expect(ready(), isFalse);
        bind.complete(WASISocketResult<WASIUdpBinding>.ok(binding));
        await Future<void>.delayed(Duration.zero);
        expect(ready(), isTrue);
        expect(
          p2.resultError(
            imports['wasi:sockets/udp@0.2.0.udp-socket.finish-bind']!(<Object?>[
                  socket,
                ])!
                as ComponentValueData,
          ),
          isNull,
        );
        expect(ready(), isFalse);
        binding.sendReady = true;
        expect(ready(), isTrue);
      },
    );

    test('socket subscriptions keep their parent sockets live', () {
      final sockets = WASIPreview2SocketsHost();
      final imports = sockets.imports;
      final tcp = p2.resultHandle(
        imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );
      final udp = p2.resultHandle(
        imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );
      final tcpPollable =
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.subscribe']!(<Object?>[
                tcp,
              ])!
              as int;
      final udpPollable =
          imports['wasi:sockets/udp@0.2.0.udp-socket.subscribe']!(<Object?>[
                udp,
              ])!
              as int;

      expect(
        () => sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', tcp),
        throwsStateError,
      );
      expect(
        () => sockets.table.dropNamed('wasi:sockets/udp@0.2.0.udp-socket', udp),
        throwsStateError,
      );

      sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', tcpPollable);
      sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', udpPollable);
      sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', tcp);
      sockets.table.dropNamed('wasi:sockets/udp@0.2.0.udp-socket', udp);
    });

    test('connected TCP streams keep their socket live', () {
      final backend = _ClosableSocketsBackend();
      final sockets = WASIPreview2SocketsHost(backend: backend);
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final socket = p2.resultHandle(
        imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );
      imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(<Object?>[
        socket,
        network,
        p2.ipv4SocketAddress(port: 8080),
      ]);
      final streams = p2.resultPair(
        imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-connect']!(<Object?>[
              socket,
            ])!
            as ComponentValueData,
      );
      final inputPollable =
          sockets
                  .streamsHost
                  .imports['wasi:io/streams@0.2.0.input-stream.subscribe']!(
                <Object?>[streams.$1],
              )!
              as int;
      final outputPollable =
          sockets
                  .streamsHost
                  .imports['wasi:io/streams@0.2.0.output-stream.subscribe']!(
                <Object?>[streams.$2],
              )!
              as int;

      expect(
        () => sockets.table.dropNamed(
          'wasi:sockets/tcp@0.2.0.tcp-socket',
          socket,
        ),
        throwsStateError,
      );
      expect(
        () => sockets.table.dropNamed(
          'wasi:io/streams@0.2.0.input-stream',
          streams.$1,
        ),
        throwsStateError,
      );
      expect(
        () => sockets.table.dropNamed(
          'wasi:io/streams@0.2.0.output-stream',
          streams.$2,
        ),
        throwsStateError,
      );

      sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', inputPollable);
      sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', outputPollable);
      sockets.table.dropNamed('wasi:io/streams@0.2.0.input-stream', streams.$1);
      sockets.table.dropNamed(
        'wasi:io/streams@0.2.0.output-stream',
        streams.$2,
      );
      sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', socket);
      expect(backend.closeCount, 1);
    });

    test('accepted TCP streams keep their connected socket live', () async {
      final listener = _SemanticsTcpListener(_testTcpConnection());
      final backend = _ClosableSocketsBackend(
        tcpListenFuture: Future.value(
          WASISocketResult<WASITcpListener<WASITcpConnection>>.ok(listener),
        ),
      );
      final sockets = WASIPreview2SocketsHost(backend: backend);
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final listeningSocket = p2.resultHandle(
        imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );
      imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-bind']!(<Object?>[
        listeningSocket,
        network,
        p2.ipv4SocketAddress(port: 8080),
      ]);
      imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-bind']!(<Object?>[
        listeningSocket,
      ]);
      imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-listen']!(<Object?>[
        listeningSocket,
      ]);
      await Future<void>.delayed(Duration.zero);
      final finishListen =
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-listen']!(<Object?>[
                listeningSocket,
              ])!
              as ComponentValueData;
      expect(p2.resultError(finishListen), isNull);
      final accepted = p2.resultTriple(
        imports['wasi:sockets/tcp@0.2.0.tcp-socket.accept']!(<Object?>[
              listeningSocket,
            ])!
            as ComponentValueData,
      );

      expect(
        () => sockets.table.dropNamed(
          'wasi:sockets/tcp@0.2.0.tcp-socket',
          accepted.$1,
        ),
        throwsStateError,
      );
      sockets.table.dropNamed(
        'wasi:io/streams@0.2.0.input-stream',
        accepted.$2,
      );
      sockets.table.dropNamed(
        'wasi:io/streams@0.2.0.output-stream',
        accepted.$3,
      );
      sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', accepted.$1);
      sockets.table.dropNamed(
        'wasi:sockets/tcp@0.2.0.tcp-socket',
        listeningSocket,
      );
    });

    test('UDP stream pollables keep streams and their socket live', () {
      final sockets = WASIPreview2SocketsHost(
        backend: _ClosableSocketsBackend(),
      );
      final imports = sockets.imports;
      final streams = _boundUdpStreams(sockets, p2.none());
      final socketPollable =
          imports['wasi:sockets/udp@0.2.0.udp-socket.subscribe']!(<Object?>[
                streams.$1,
              ])!
              as int;
      final incomingPollable =
          imports['wasi:sockets/udp@0.2.0.incoming-datagram-stream.subscribe']!(
                <Object?>[streams.$2],
              )!
              as int;
      final outgoingPollable =
          imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.subscribe']!(
                <Object?>[streams.$3],
              )!
              as int;

      expect(
        () => sockets.table.dropNamed(
          'wasi:sockets/udp@0.2.0.udp-socket',
          streams.$1,
        ),
        throwsStateError,
      );
      expect(
        () => sockets.table.dropNamed(
          'wasi:sockets/udp@0.2.0.incoming-datagram-stream',
          streams.$2,
        ),
        throwsStateError,
      );
      expect(
        () => sockets.table.dropNamed(
          'wasi:sockets/udp@0.2.0.outgoing-datagram-stream',
          streams.$3,
        ),
        throwsStateError,
      );

      sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', socketPollable);
      sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', incomingPollable);
      sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', outgoingPollable);
      sockets.table.dropNamed(
        'wasi:sockets/udp@0.2.0.incoming-datagram-stream',
        streams.$2,
      );
      sockets.table.dropNamed(
        'wasi:sockets/udp@0.2.0.outgoing-datagram-stream',
        streams.$3,
      );
      sockets.table.dropNamed('wasi:sockets/udp@0.2.0.udp-socket', streams.$1);
    });

    test('socket child resources clean up in dependency order', () async {
      final table = ComponentResourceTable();
      final backend = _ClosableSocketsBackend();
      final sockets = WASIPreview2SocketsHost(table: table, backend: backend);
      await table.runScoped(() {
        final imports = sockets.imports;
        final network =
            imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                  const <Object?>[],
                )!
                as int;
        final tcp = p2.resultHandle(
          imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
                <Object?>[p2.enumValue('ipv4', 0)],
              )!
              as ComponentValueData,
        );
        imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(<Object?>[
          tcp,
          network,
          p2.ipv4SocketAddress(port: 8080),
        ]);
        final tcpStreams = p2.resultPair(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-connect']!(
                <Object?>[tcp],
              )!
              as ComponentValueData,
        );
        sockets
            .streamsHost
            .imports['wasi:io/streams@0.2.0.input-stream.subscribe']!(<Object?>[
          tcpStreams.$1,
        ]);
        sockets
            .streamsHost
            .imports['wasi:io/streams@0.2.0.output-stream.subscribe']!(
          <Object?>[tcpStreams.$2],
        );

        final udp = p2.resultHandle(
          imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!(
                <Object?>[p2.enumValue('ipv4', 0)],
              )!
              as ComponentValueData,
        );
        imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
          udp,
          network,
          p2.ipv4SocketAddress(port: 8081),
        ]);
        imports['wasi:sockets/udp@0.2.0.udp-socket.finish-bind']!(<Object?>[
          udp,
        ]);
        final udpStreams = p2.resultPair(
          imports['wasi:sockets/udp@0.2.0.udp-socket.stream']!(<Object?>[
                udp,
                p2.none(),
              ])!
              as ComponentValueData,
        );
        imports['wasi:sockets/udp@0.2.0.incoming-datagram-stream.subscribe']!(
          <Object?>[udpStreams.$1],
        );
        imports['wasi:sockets/udp@0.2.0.outgoing-datagram-stream.subscribe']!(
          <Object?>[udpStreams.$2],
        );
      });

      expect(table.activeCount, 0);
      expect(backend.closeCount, 1);
      expect(backend.udpCloseCount, 1);
    });

    test('dropping TCP and UDP socket resources closes their backends', () {
      final backend = _ClosableSocketsBackend();
      final sockets = WASIPreview2SocketsHost(backend: backend);
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                const <Object?>[],
              )!
              as int;
      final tcp = p2.resultHandle(
        imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );
      final udp = p2.resultHandle(
        imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as ComponentValueData,
      );

      imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(<Object?>[
        tcp,
        network,
        p2.ipv4SocketAddress(port: 8080),
      ]);
      final tcpStreams = p2.resultPair(
        imports['wasi:sockets/tcp@0.2.0.tcp-socket.finish-connect']!(<Object?>[
              tcp,
            ])!
            as ComponentValueData,
      );
      imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
        udp,
        network,
        p2.ipv4SocketAddress(port: 8081),
      ]);
      imports['wasi:sockets/udp@0.2.0.udp-socket.finish-bind']!(<Object?>[udp]);

      sockets.table.dropNamed(
        'wasi:io/streams@0.2.0.input-stream',
        tcpStreams.$1,
      );
      sockets.table.dropNamed(
        'wasi:io/streams@0.2.0.output-stream',
        tcpStreams.$2,
      );
      sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', tcp);
      sockets.table.dropNamed('wasi:sockets/udp@0.2.0.udp-socket', udp);

      expect(backend.closeCount, 1);
      expect(backend.udpCloseCount, 1);
    });
  });
}

final class _CountingRandom implements math.Random {
  int nextIntCalls = 0;

  @override
  bool nextBool() => false;

  @override
  double nextDouble() => 0;

  @override
  int nextInt(int max) {
    nextIntCalls++;
    return 0;
  }
}

final class _FailingSocketsBackend implements WASISocketsBackend {
  const _FailingSocketsBackend();

  @override
  WASISocketOperation<WASITcpBinding> startTcpBind(
    WASIIpSocketAddress localAddress,
  ) => WASISocketOperation<WASITcpBinding>.completed(
    WASISocketResult<WASITcpBinding>.ok(p2.TestTcpBinding(localAddress)),
  );

  @override
  WASISocketOperation<WASITcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
    WASITcpBinding? binding,
  }) => WASISocketOperation<WASITcpConnection>.completed(
    const WASISocketResult<WASITcpConnection>.error('connection-refused'),
  );

  @override
  WASISocketOperation<WASITcpListener<WASITcpConnection>> startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
    WASITcpBinding? binding,
  }) => WASISocketOperation<WASITcpListener<WASITcpConnection>>.completed(
    const WASISocketResult<WASITcpListener<WASITcpConnection>>.error(
      'not-supported',
    ),
  );

  @override
  WASISocketOperation<WASIUdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  ) => WASISocketOperation<WASIUdpBinding>.completed(
    const WASISocketResult<WASIUdpBinding>.error('not-supported'),
  );
}

final class _ClosableSocketsBackend implements WASISocketsBackend {
  _ClosableSocketsBackend({
    this.udpBindingFactory,
    this.tcpBindFuture,
    this.tcpListenFuture,
    this.udpBindFuture,
  });

  final WASIUdpBinding Function(WASIIpSocketAddress address)? udpBindingFactory;
  final Future<WASISocketResult<WASITcpBinding>>? tcpBindFuture;
  final Future<WASISocketResult<WASITcpListener<WASITcpConnection>>>?
  tcpListenFuture;
  final Future<WASISocketResult<WASIUdpBinding>>? udpBindFuture;
  late final p2.TestTcpConnection connected;
  int closeCount = 0;
  int tcpConnectCount = 0;
  int tcpListenCount = 0;
  int udpCloseCount = 0;

  @override
  WASISocketOperation<WASITcpBinding> startTcpBind(
    WASIIpSocketAddress localAddress,
  ) {
    final future = tcpBindFuture;
    return future == null
        ? WASISocketOperation<WASITcpBinding>.completed(
            WASISocketResult<WASITcpBinding>.ok(
              p2.TestTcpBinding(localAddress),
            ),
          )
        : WASISocketOperation<WASITcpBinding>.pending(future);
  }

  @override
  WASISocketOperation<WASITcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
    WASITcpBinding? binding,
  }) {
    tcpConnectCount++;
    connected = p2.TestTcpConnection(
      WASIIpSocketAddress.ipv4(port: 3000, a: 127, b: 0, c: 0, d: 1),
      remoteAddress,
      onClose: () => closeCount++,
    );
    return WASISocketOperation.completed(WASISocketResult.ok(connected));
  }

  @override
  WASISocketOperation<WASITcpListener<WASITcpConnection>> startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
    WASITcpBinding? binding,
  }) {
    tcpListenCount++;
    final future = tcpListenFuture;
    return future == null
        ? WASISocketOperation<WASITcpListener<WASITcpConnection>>.completed(
            const WASISocketResult<WASITcpListener<WASITcpConnection>>.error(
              'not-supported',
            ),
          )
        : WASISocketOperation<WASITcpListener<WASITcpConnection>>.pending(
            future,
          );
  }

  @override
  WASISocketOperation<WASIUdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  ) {
    final future = udpBindFuture;
    return future == null
        ? WASISocketOperation<WASIUdpBinding>.completed(
            WASISocketResult<WASIUdpBinding>.ok(
              udpBindingFactory?.call(localAddress) ??
                  _ClosableUdpBinding(localAddress, () => udpCloseCount++),
            ),
          )
        : WASISocketOperation<WASIUdpBinding>.pending(future);
  }
}

final class _SemanticsTcpListener
    implements WASITcpListener<WASITcpConnection> {
  _SemanticsTcpListener([WASITcpConnection? connection])
    : _connection = connection,
      ready = connection != null;

  WASITcpConnection? _connection;
  bool ready;

  @override
  WASIIpSocketAddress get localAddress =>
      WASIIpSocketAddress.ipv4(port: 8080, a: 127, b: 0, c: 0, d: 1);

  @override
  bool get canAccept => ready;

  @override
  Future<void> waitAccept() => Future<void>.value();

  @override
  WASISocketResult<WASITcpConnection> accept() {
    final connection = _connection;
    if (connection == null) {
      return const WASISocketResult<WASITcpConnection>.error('would-block');
    }
    _connection = null;
    ready = false;
    return WASISocketResult<WASITcpConnection>.ok(connection);
  }

  @override
  void close() {}
}

final class _SemanticsUdpBinding implements WASIUdpBinding {
  _SemanticsUdpBinding({
    required this.sendCapacity,
    this.failSendCall,
    this.sendReady = true,
  }) : localAddress = WASIIpSocketAddress.ipv4(
         port: 8081,
         a: 127,
         b: 0,
         c: 0,
         d: 1,
       );

  @override
  final WASIIpSocketAddress localAddress;

  @override
  final BigInt sendCapacity;

  final int? failSendCall;
  final List<WASIDatagram> sent = [];
  int sendCalls = 0;
  bool sendReady;

  @override
  bool get canReceive => false;

  @override
  bool get canSend => sendReady;

  @override
  Future<void> waitReceive() => Future<void>.value();

  @override
  Future<void> waitSend() => Future<void>.value();

  @override
  WASISocketResult<WASIDatagram?> tryReceive() => const WASISocketResult.ok();

  @override
  bool get isClosed => false;

  @override
  WASISocketResult<void> trySend(WASIDatagram datagram) {
    sendCalls++;
    if (sendCalls == failSendCall) {
      return const WASISocketResult.error('remote-unreachable');
    }
    sent.add(datagram);
    return const WASISocketResult.ok();
  }

  @override
  void close() {}
}

final class _ClosableUdpBinding implements WASIUdpBinding {
  const _ClosableUdpBinding(this.localAddress, this._onClose);

  final void Function() _onClose;

  @override
  final WASIIpSocketAddress localAddress;

  @override
  BigInt get sendCapacity => BigInt.one;

  @override
  bool get canReceive => false;

  @override
  bool get canSend => true;

  @override
  Future<void> waitReceive() => Future<void>.value();

  @override
  Future<void> waitSend() => Future<void>.value();

  @override
  WASISocketResult<WASIDatagram?> tryReceive() => const WASISocketResult.ok();

  @override
  bool get isClosed => false;

  @override
  WASISocketResult<void> trySend(WASIDatagram datagram) =>
      const WASISocketResult.ok();

  @override
  void close() => _onClose();
}

(int, int, int) _boundUdpStreams(
  WASIPreview2SocketsHost sockets,
  ComponentValueData remoteAddress,
) {
  final imports = sockets.imports;
  final network =
      imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
            const <Object?>[],
          )!
          as int;
  final socket = p2.resultHandle(
    imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!(
          <Object?>[p2.enumValue('ipv4', 0)],
        )!
        as ComponentValueData,
  );
  imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
    socket,
    network,
    p2.ipv4SocketAddress(port: 8081),
  ]);
  final finish =
      imports['wasi:sockets/udp@0.2.0.udp-socket.finish-bind']!(<Object?>[
            socket,
          ])!
          as ComponentValueData;
  expect(p2.resultError(finish), isNull);
  final streams = p2.resultPair(
    imports['wasi:sockets/udp@0.2.0.udp-socket.stream']!(<Object?>[
          socket,
          remoteAddress,
        ])!
        as ComponentValueData,
  );
  return (socket, streams.$1, streams.$2);
}

WASITcpConnection _testTcpConnection() => p2.TestTcpConnection(
  WASIIpSocketAddress.ipv4(port: 8080, a: 127, b: 0, c: 0, d: 1),
  WASIIpSocketAddress.ipv4(port: 9000, a: 127, b: 0, c: 0, d: 1),
);
