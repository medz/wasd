@TestOn('vm')
library;

import 'dart:async';
import 'dart:io' as io;

import 'package:test/test.dart';
import 'package:wasd/src/wasi/preview2/native/sockets.dart' as native;
import 'package:wasd/wasi.dart';
import 'package:wasd/wasm.dart';

import 'support/preview2_sockets.dart' as p2;

void main() {
  group('WASI 0.2.12 native sockets', () {
    test('native DNS classifies Dart resolver failures', () {
      expect(
        native.resolverErrorCode(
          const io.SocketException(
            'Temporary failure in name resolution',
            osError: io.OSError('EAI_AGAIN', -3),
          ),
        ),
        'temporary-resolver-failure',
      );
      expect(
        native.resolverErrorCode(
          const io.SocketException(
            'Non-recoverable resolver failure',
            osError: io.OSError('EAI_FAIL', -4),
          ),
        ),
        'permanent-resolver-failure',
      );
      expect(
        native.resolverErrorCode(
          const io.SocketException('No address associated with hostname'),
        ),
        'name-unresolvable',
      );
      expect(
        native.resolverErrorCode(StateError('unclassified resolver failure')),
        'name-unresolvable',
      );
    });

    test('native UDP receive accepts the maximum u64 result count', () async {
      final sockets = WASIPreview2NativeSocketsHost();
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
            as WasmComponentValueData,
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
                socket,
                network,
                p2.ipv4SocketAddress(port: 0),
              ])!
              as WasmComponentValueData,
        ),
        isNull,
      );
      expect(p2.resultError(await p2.finishUdpBind(sockets, socket)), isNull);
      final streams = p2.resultPair(
        imports['wasi:sockets/udp@0.2.0.udp-socket.stream']!(<Object?>[
              socket,
              p2.none(),
            ])!
            as WasmComponentValueData,
      );

      final result =
          imports['wasi:sockets/udp@0.2.0.incoming-datagram-stream.receive']!(
                <Object?>[streams.$1, (BigInt.one << 64) - BigInt.one],
              )!
              as WasmComponentValueData;

      expect(p2.resultError(result), isNull);
      expect(result.associatedValue!.items, isEmpty);
      sockets.table.dropNamed(
        'wasi:sockets/udp@0.2.0.incoming-datagram-stream',
        streams.$1,
      );
      sockets.table.dropNamed(
        'wasi:sockets/udp@0.2.0.outgoing-datagram-stream',
        streams.$2,
      );
      sockets.table.dropNamed('wasi:sockets/udp@0.2.0.udp-socket', socket);
    });

    test('native listener termination preserves queued connections', () async {
      final server = await io.ServerSocket.bind(
        io.InternetAddress.loopbackIPv4,
        0,
        backlog: 1,
      );
      addTearDown(server.close);
      final listener = native.NativeTcpListener(server);
      addTearDown(listener.close);
      final client = await io.Socket.connect(
        io.InternetAddress.loopbackIPv4,
        listener.localAddress.port,
      );
      final clientClosed = Completer<void>();
      client.listen(
        (_) {},
        onDone: clientClosed.complete,
        onError: (Object _) {
          if (!clientClosed.isCompleted) {
            clientClosed.complete();
          }
        },
      );
      addTearDown(client.destroy);
      await listener.waitAccept();
      expect(listener.canAccept, isTrue);

      await server.close();
      await p2.waitUntil(() => listener.isClosed);

      final accept = listener.accept();
      expect(accept.isOk, isTrue, reason: accept.errorCode);
      accept.value!.dispose!();
      await clientClosed.future.timeout(const Duration(seconds: 5));
      final exhausted = listener.accept();
      expect(exhausted.isOk, isFalse);
      expect(exhausted.errorCode, 'connection-aborted');
    });

    test('native TCP bind and socket options do not report fake success', () {
      final sockets = WASIPreview2NativeSocketsHost();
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
            as WasmComponentValueData,
      );
      final udp = p2.resultHandle(
        imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!(
              <Object?>[p2.enumValue('ipv4', 0)],
            )!
            as WasmComponentValueData,
      );

      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-bind']!(<Object?>[
                tcp,
                network,
                p2.ipv4SocketAddress(port: 0),
              ])!
              as WasmComponentValueData,
        ),
        'not-supported',
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/tcp@0.2.0.tcp-socket.set-hop-limit']!(<Object?>[
                tcp,
                64,
              ])!
              as WasmComponentValueData,
        ),
        'not-supported',
      );
      expect(
        p2.resultError(
          imports['wasi:sockets/udp@0.2.0.udp-socket.set-unicast-hop-limit']!(
                <Object?>[udp, 64],
              )!
              as WasmComponentValueData,
        ),
        'not-supported',
      );
    });

    test(
      'native TCP send shutdown flushes and socket drops close OS resources',
      () async {
        final server = await io.ServerSocket.bind(
          io.InternetAddress.loopbackIPv4,
          0,
        );
        final accepted = Completer<io.Socket>();
        final serverSubscription = server.listen(accepted.complete);
        addTearDown(() async {
          await serverSubscription.cancel();
          await server.close();
        });

        final sockets = WASIPreview2NativeSocketsHost();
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
              as WasmComponentValueData,
        );
        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(
                  <Object?>[
                    tcp,
                    network,
                    p2.ipv4SocketAddress(port: server.port),
                  ],
                )!
                as WasmComponentValueData,
          ),
          isNull,
        );
        final tcpFinish = await p2.finishTcpConnect(sockets, tcp);
        expect(p2.resultError(tcpFinish), isNull);
        final tcpStreams = p2.resultPair(tcpFinish);
        final peer = await accepted.future.timeout(const Duration(seconds: 5));
        final peerReceived = Completer<List<int>>();
        final received = <int>[];
        peer.listen(
          received.addAll,
          onDone: () => peerReceived.complete(List<int>.of(received)),
          onError: (Object error, StackTrace stackTrace) {
            if (!peerReceived.isCompleted) {
              peerReceived.completeError(error, stackTrace);
            }
          },
        );
        addTearDown(peer.destroy);

        const sentBeforeShutdown = <int>[1, 2, 3, 4];
        final write =
            sockets
                    .streamsHost
                    .imports['wasi:io/streams@0.2.0.output-stream.blocking-write-and-flush']!(
                  <Object?>[
                    tcpStreams.$2,
                    p2.listValue(<WasmComponentValueData>[
                      for (final byte in sentBeforeShutdown) p2.integer(byte),
                    ]),
                  ],
                )!
                as WasmComponentValueData;
        expect(p2.resultError(write), isNull);

        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.shutdown']!(<Object?>[
                  tcp,
                  p2.enumValue('send', 1),
                ])!
                as WasmComponentValueData,
          ),
          isNull,
        );
        expect(
          await peerReceived.future.timeout(const Duration(seconds: 5)),
          sentBeforeShutdown,
        );

        const receivedAfterShutdown = <int>[9, 8, 7];
        peer.add(receivedAfterShutdown);
        await peer.flush();
        await p2.waitUntil(
          () => sockets.streamsHost.inputStream(tcpStreams.$1).isReadable,
        );
        final read =
            sockets
                    .streamsHost
                    .imports['wasi:io/streams@0.2.0.input-stream.read']!(
                  <Object?>[
                    tcpStreams.$1,
                    BigInt.from(receivedAfterShutdown.length),
                  ],
                )!
                as WasmComponentValueData;
        expect(p2.resultError(read), isNull);
        expect(
          read.associatedValue!.items
              .map((byte) => (byte.integer! as num).toInt())
              .toList(growable: false),
          receivedAfterShutdown,
        );
        sockets.table.dropNamed(
          'wasi:io/streams@0.2.0.input-stream',
          tcpStreams.$1,
        );
        sockets.table.dropNamed(
          'wasi:io/streams@0.2.0.output-stream',
          tcpStreams.$2,
        );
        sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', tcp);

        final udp = p2.resultHandle(
          imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!(
                <Object?>[p2.enumValue('ipv4', 0)],
              )!
              as WasmComponentValueData,
        );
        expect(
          p2.resultError(
            imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
                  udp,
                  network,
                  p2.ipv4SocketAddress(port: 0),
                ])!
                as WasmComponentValueData,
          ),
          isNull,
        );
        expect(p2.resultError(await p2.finishUdpBind(sockets, udp)), isNull);
        final localAddress =
            imports['wasi:sockets/udp@0.2.0.udp-socket.local-address']!(
                  <Object?>[udp],
                )!
                as WasmComponentValueData;
        expect(p2.resultError(localAddress), isNull);
        final address = localAddress.associatedValue!;
        expect(address.label, 'ipv4');
        final port = (address.associatedValue!.items.first.integer! as num)
            .toInt();
        expect(port, greaterThan(0));
        sockets.table.dropNamed('wasi:sockets/udp@0.2.0.udp-socket', udp);
        await Future<void>.delayed(Duration.zero);

        final rebound = await _bindUdpEventually(port);
        rebound.close();
      },
    );
  });
}

Future<io.RawDatagramSocket> _bindUdpEventually(int port) async {
  for (var attempt = 0; ; attempt++) {
    try {
      return await io.RawDatagramSocket.bind(
        io.InternetAddress.loopbackIPv4,
        port,
        reuseAddress: false,
      );
    } on io.SocketException {
      if (attempt == 19) {
        rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }
}
