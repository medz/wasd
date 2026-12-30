import 'dart:async';
import 'dart:io' as io;
import 'dart:typed_data';

import '../../../host/native/sockets.dart';
import '../../../host/sockets.dart';
import '../io.dart';
import '../sockets.dart';

/// Dart VM-backed WASI 0.2 sockets host.
final class WASIPreview2NativeSocketsHost extends WASIPreview2SocketsHost {
  /// Creates a Preview2 sockets host backed by `dart:io`.
  WASIPreview2NativeSocketsHost({
    super.table,
    super.pollHost,
    super.streamsHost,
    WASIAddressResolver? resolveAddresses,
  }) : super(
         resolveAddresses: resolveAddresses ?? resolveNativeAddresses,
         backend: _NativeSocketsBackend(),
       );
}

final class _NativeSocketsBackend
    implements WASIPreview2SocketsBackend, WASIPreview2SocketOptionsBackend {
  @override
  bool get supportsTcpSocketOptions => false;

  @override
  bool get supportsUdpSocketOptions => false;

  @override
  WASISocketOperation<WASIIpSocketAddress> startTcpBind(
    WASIIpSocketAddress localAddress,
  ) {
    return WASISocketOperation<WASIIpSocketAddress>.completed(
      const WASISocketResult<WASIIpSocketAddress>.error('not-supported'),
    );
  }

  @override
  WASISocketOperation<WASIPreview2TcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
  }) => connectTcp<WASIPreview2TcpConnection>(
    remoteAddress,
    localAddress,
    connect: _tcpConnection,
    dispose: (connection) => connection.dispose!(),
  );

  @override
  WASISocketOperation<WASITcpListener<WASIPreview2TcpConnection>>
  startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
  }) => WASISocketOperation.completed(
    const WASISocketResult.error('not-supported'),
  );

  @override
  WASISocketOperation<WASIPreview2UdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  ) => bindUdp<WASIPreview2UdpBinding>(
    localAddress,
    _NativeUdpBinding.new,
    (binding) => binding.close(),
  );
}

final class _NativeUdpBinding extends NativeDatagramSocket
    implements WASIPreview2UdpBinding {
  _NativeUdpBinding(super.socket);

  @override
  BigInt get sendCapacity => BigInt.from(64);

  @override
  WASISocketResult<List<WASIDatagram>> receive(BigInt maxResults) {
    if (isClosed) return const WASISocketResult.error('invalid-state');
    final datagrams = <WASIDatagram>[];
    final limit = maxResults.toInt();
    while (datagrams.length < limit) {
      final datagram = read();
      if (datagram == null) break;
      datagrams.add(datagram);
    }
    return WASISocketResult.ok(datagrams);
  }

  @override
  WASISocketResult<void> send(WASIDatagram datagram) => trySend(datagram);
}

WASIPreview2TcpConnection _tcpConnection(io.Socket socket) {
  final input = WASIPreview2InputStream();
  var disposed = false;
  var receiveShutdown = false;
  var sendShutdown = false;
  Future<void>? sendClose;
  late final StreamSubscription<Uint8List> subscription;
  final output = WASIPreview2OutputStream(
    onWrite: (bytes) {
      if (disposed || sendShutdown) {
        return 'socket is closed';
      }
      try {
        socket.add(bytes);
        return null;
      } on Object catch (error) {
        return error.toString();
      }
    },
  );
  void dispose() {
    if (disposed) {
      return;
    }
    disposed = true;
    receiveShutdown = true;
    sendShutdown = true;
    output.close();
    input.close();
    subscription.cancel();
    socket.destroy();
  }

  Future<void> closeSend() => sendClose ??= (() async {
    try {
      await socket.flush();
    } on Object {
      // Closing still needs to run after a failed flush.
    }
    try {
      // Socket.close() closes only the IOSink/send half; destroy() closes both,
      // so the receive subscription remains active.
      await socket.close();
    } on Object {
      // Socket shutdown is best-effort after the synchronous WASI result.
    }
  })();

  String? shutdown(String type) {
    if (disposed) {
      return 'invalid-state';
    }
    if (type == 'receive') {
      if (!receiveShutdown) {
        receiveShutdown = true;
        input.close();
        unawaited(subscription.cancel());
      }
      return null;
    }
    if (type == 'send') {
      if (!sendShutdown) {
        sendShutdown = true;
        output.close();
        unawaited(closeSend());
      }
      return null;
    }
    if (type == 'both') {
      receiveShutdown = true;
      sendShutdown = true;
      input.close();
      output.close();
      unawaited(closeSend().whenComplete(subscription.cancel));
      return null;
    }
    return 'invalid-argument';
  }

  subscription = socket.listen(
    (bytes) {
      if (!disposed && !receiveShutdown) {
        input.append(bytes);
      }
    },
    onError: (Object error) => input.fail(error.toString()),
    onDone: input.close,
    cancelOnError: false,
  );
  return WASIPreview2TcpConnection(
    inputStream: input,
    outputStream: output,
    localAddress: socketEndpoint(socket.address, socket.port),
    remoteAddress: socketEndpoint(socket.remoteAddress, socket.remotePort),
    shutdown: shutdown,
    dispose: dispose,
  );
}
