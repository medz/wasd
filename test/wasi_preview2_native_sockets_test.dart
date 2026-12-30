@TestOn('vm')
library;

import 'dart:async';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:wasd/component.dart';
import 'package:wasd/src/host/native/sockets.dart' as sockets;
import 'package:wasd/wasi.dart';

import 'support/preview2_sockets.dart' as p2;
import 'support/socket_connect.dart';

void main() {
  group('WASI 0.2.12 native sockets', () {
    test('dropping a pending TCP connection cancels the system task', () async {
      final overrides = TrackingSocketStartConnectOverrides();
      await io.IOOverrides.runWithIOOverrides(() async {
        final host = _nativeSockets();
        final imports = host.imports;
        final network =
            imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                  const [],
                )!
                as int;
        final tcp = p2.resultHandle(
          imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!([
                p2.enumValue('ipv4', 0),
              ])!
              as ComponentValueData,
        );
        final result =
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!([
                  tcp,
                  network,
                  p2.ipv4SocketAddress(port: 80),
                ])!
                as ComponentValueData;
        expect(p2.resultError(result), isNull);
        host.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', tcp);
        await Future<void>.delayed(Duration.zero);
        expect(overrides.cancelled, isTrue);
      }, overrides);
    });

    test('native DNS classifies Dart resolver failures', () {
      expect(
        sockets.resolverErrorCode(
          const io.SocketException(
            'Temporary failure in name resolution',
            osError: io.OSError('EAI_AGAIN', -3),
          ),
        ),
        'temporary-resolver-failure',
      );
      expect(
        sockets.resolverErrorCode(
          const io.SocketException(
            'Non-recoverable resolver failure',
            osError: io.OSError('EAI_FAIL', -4),
          ),
        ),
        'permanent-resolver-failure',
      );
      expect(
        sockets.resolverErrorCode(
          const io.SocketException('No address associated with hostname'),
        ),
        'name-unresolvable',
      );
      expect(
        sockets.resolverErrorCode(StateError('unclassified resolver failure')),
        'name-unresolvable',
      );
    });

    test('native UDP rejects IPv6 metadata it cannot preserve', () async {
      final sockets = _nativeSockets();
      final imports = sockets.imports;
      final network =
          imports['wasi:sockets/instance-network@0.2.0.instance-network']!([])
              as int;
      final socket = p2.resultHandle(
        imports['wasi:sockets/udp-create-socket@0.2.0.create-udp-socket']!([
              p2.enumValue('ipv6', 1),
            ])
            as ComponentValueData,
      );
      addTearDown(
        () => sockets.table.dropNamed(
          'wasi:sockets/udp@0.2.0.udp-socket',
          socket,
        ),
      );
      for (final (flowInfo, scopeId) in [(1, 0), (0, 1)]) {
        final start =
            imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!([
                  socket,
                  network,
                  p2.ipv6SocketAddress(
                    port: 0,
                    flowInfo: flowInfo,
                    scopeId: scopeId,
                  ),
                ])
                as ComponentValueData;
        expect(p2.resultError(start), isNull);
        expect(
          p2.resultError(await p2.finishUdpBind(sockets, socket)),
          'not-supported',
        );
      }
    });

    test('native UDP pauses a full queue and resumes after a read', () async {
      final socket = _DatagramSource();
      final endpoint = sockets.NativeDatagramSocket(socket);
      addTearDown(endpoint.close);
      socket.add(io.RawSocketEvent.read);
      expect(socket.readEventsEnabled, isFalse);
      expect(socket.received, 256);
      expect(endpoint.tryReceive().value!.data, [0]);
      expect(socket.readEventsEnabled, isTrue);
      socket.add(io.RawSocketEvent.read);
      expect(socket.received, 257);
      expect(endpoint.tryReceive().value!.data, [1]);
      endpoint.close();
      expect(endpoint.tryReceive().value, isNull);
    });

    test('native UDP receive accepts the maximum u64 result count', () async {
      final sockets = _nativeSockets();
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
      expect(
        p2.resultError(
          imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
                socket,
                network,
                p2.ipv4SocketAddress(port: 0),
              ])!
              as ComponentValueData,
        ),
        isNull,
      );
      expect(p2.resultError(await p2.finishUdpBind(sockets, socket)), isNull);
      final streams = p2.resultPair(
        imports['wasi:sockets/udp@0.2.0.udp-socket.stream']!(<Object?>[
              socket,
              p2.none(),
            ])!
            as ComponentValueData,
      );

      final result =
          imports['wasi:sockets/udp@0.2.0.incoming-datagram-stream.receive']!(
                <Object?>[streams.$1, (BigInt.one << 64) - BigInt.one],
              )!
              as ComponentValueData;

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
      final listener = sockets.NativeTcpListener<io.Socket>(
        server,
        backlog: 4,
        connect: (socket) => socket,
        dispose: (socket) => socket.destroy(),
      );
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
      accept.value!.destroy();
      await clientClosed.future.timeout(const Duration(seconds: 5));
      final exhausted = listener.accept();
      expect(exhausted.isOk, isFalse);
      expect(exhausted.errorCode, 'connection-aborted');
    });

    test('TCP bind keeps its port through listen and accept', () async {
      final sockets = _nativeSockets();
      await sockets.table.runScoped(() async {
        final imports = sockets.imports;
        final network =
            imports['wasi:sockets/instance-network@0.2.0.instance-network']!(
                  const [],
                )
                as int;
        final tcp = p2.resultHandle(
          imports['wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket']!([
                p2.enumValue('ipv4', 0),
              ])
              as ComponentValueData,
        );
        ComponentValueData call(String operation, List<Object?> args) =>
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.$operation']!(args)
                as ComponentValueData;
        final start = call('start-bind', [
          tcp,
          network,
          p2.ipv4SocketAddress(port: 0),
        ]);
        if (!io.Platform.isLinux && !io.Platform.isMacOS) {
          expect(p2.resultError(start), 'not-supported');
          return;
        }
        expect(p2.resultError(start), isNull);
        expect(p2.resultError(call('finish-bind', [tcp])), isNull);
        final address = call('local-address', [
          tcp,
        ]).associatedValue!.associatedValue!;
        final port = address.items.first.integer! as int;
        expect(port, isPositive);
        expect(p2.resultError(call('set-hop-limit', [tcp, 42])), isNull);
        expect(p2.resultError(call('start-listen', [tcp])), isNull);
        expect(p2.resultError(call('finish-listen', [tcp])), isNull);
        expect(
          p2.resultError(call('set-listen-backlog-size', [tcp, BigInt.one])),
          'not-supported',
        );
        final pollable =
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.subscribe']!([tcp])
                as int;
        bool ready() =>
            sockets.pollHost.imports['wasi:io/poll@0.2.0.pollable.ready']!([
                  pollable,
                ])
                as bool;
        expect(ready(), isFalse);
        expect(p2.resultError(call('accept', [tcp])), 'would-block');
        final peer = await io.Socket.connect(
          io.InternetAddress.loopbackIPv4,
          port,
        );
        addTearDown(peer.destroy);
        await p2.waitUntil(ready);
        final (client, input, _) = p2.resultTriple(call('accept', [tcp]));
        expect(ready(), isFalse);
        sockets.table.dropNamed('wasi:io/poll@0.2.0.pollable', pollable);
        expect(p2.resultHandle(call('hop-limit', [client])), 42);
        expect(
          p2.resultError(call('set-listen-backlog-size', [client, BigInt.one])),
          'invalid-state',
        );
        sockets.table.dropNamed('wasi:sockets/tcp@0.2.0.tcp-socket', tcp);
        peer.add([37]);
        await peer.flush();
        await p2.waitUntil(
          () => sockets.streamsHost.inputStream(input).isReadable,
        );
        final read =
            sockets
                    .streamsHost
                    .imports['wasi:io/streams@0.2.0.input-stream.read']!([
                  input,
                  BigInt.one,
                ])
                as ComponentValueData;
        expect(read.associatedValue!.items.single.integer, 37);
      });
      expect(sockets.table.activeCount, isZero);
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

        final sockets = _nativeSockets();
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
        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.start-connect']!(
                  <Object?>[
                    tcp,
                    network,
                    p2.ipv4SocketAddress(port: server.port),
                  ],
                )!
                as ComponentValueData,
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
            await sockets
                    .streamsHost
                    .imports['wasi:io/streams@0.2.0.output-stream.blocking-write-and-flush']!(
                  <Object?>[
                    tcpStreams.$2,
                    p2.listValue(<ComponentValueData>[
                      for (final byte in sentBeforeShutdown) p2.integer(byte),
                    ]),
                  ],
                )!
                as ComponentValueData;
        expect(p2.resultError(write), isNull);
        expect(
          p2.resultError(
            imports['wasi:sockets/tcp@0.2.0.tcp-socket.shutdown']!(<Object?>[
                  tcp,
                  p2.enumValue('send', 1),
                ])!
                as ComponentValueData,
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
                as ComponentValueData;
        expect(p2.resultError(read), isNull);
        expect(
          read.associatedValue!.items
              .map((byte) => (byte.integer! as num).toInt())
              .toList(growable: false),
          receivedAfterShutdown,
        );
        peer.add([42]);
        await peer.flush();
        await p2.waitUntil(
          () => sockets.streamsHost.inputStream(tcpStreams.$1).isReadable,
        );
        for (var attempt = 0; attempt < 2; attempt++) {
          final shutdown =
              imports['wasi:sockets/tcp@0.2.0.tcp-socket.shutdown']!([
                    tcp,
                    p2.enumValue('receive', 0),
                  ])
                  as ComponentValueData;
          expect(p2.resultError(shutdown), isNull);
        }
        final discarded =
            sockets
                    .streamsHost
                    .imports['wasi:io/streams@0.2.0.input-stream.read']!([
                  tcpStreams.$1,
                  BigInt.one,
                ])
                as ComponentValueData;
        expect(p2.resultError(discarded), 'closed');

        expect(
          sockets.streamsHost.outputStream(tcpStreams.$2).bytes,
          isEmpty,
          reason: 'Forwarded TCP bytes must not accumulate in the host',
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
              as ComponentValueData,
        );
        expect(
          p2.resultError(
            imports['wasi:sockets/udp@0.2.0.udp-socket.start-bind']!(<Object?>[
                  udp,
                  network,
                  p2.ipv4SocketAddress(port: 0),
                ])!
                as ComponentValueData,
          ),
          isNull,
        );
        expect(p2.resultError(await p2.finishUdpBind(sockets, udp)), isNull);
        final localAddress =
            imports['wasi:sockets/udp@0.2.0.udp-socket.local-address']!(
                  <Object?>[udp],
                )!
                as ComponentValueData;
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

final class _DatagramSource extends Stream<io.RawSocketEvent>
    implements io.RawDatagramSocket {
  final _controller = StreamController<io.RawSocketEvent>(sync: true);
  int received = 0;
  @override
  final address = io.InternetAddress.loopbackIPv4;
  @override
  final int port = 9000;
  @override
  bool readEventsEnabled = true;

  void add(io.RawSocketEvent event) => _controller.add(event);

  @override
  io.Datagram? receive() => received >= 257
      ? null
      : io.Datagram(Uint8List.fromList([received++]), address, port);

  @override
  StreamSubscription<io.RawSocketEvent> listen(
    void Function(io.RawSocketEvent)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _controller.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  void close() => unawaited(_controller.close());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

WASIPreview2SocketsHost _nativeSockets() =>
    WASI.preview2(network: const {WASINetworkAccess.sockets}).socketsHost;
