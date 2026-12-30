import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io' as io;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../../../component/async_values.dart';
import '../../../host/native/socket_options.dart';
import '../../../host/native/sockets.dart';
import '../../../host/sockets.dart';
import '../sockets.dart';

part 'tcp_posix.dart';

/// Dart VM-backed WASI 0.3 sockets host.
///
/// Synchronous WIT socket calls are exposed as pending Dart callbacks while
/// `dart:io` obtains the real OS endpoint. Explicit TCP bind uses POSIX sockets
/// on Linux and macOS, preserving the endpoint through `listen` or `connect`.
final class WASIPreview3NativeSocketsHost extends WASIPreview3SocketsHost {
  /// Creates a Preview3 sockets host backed by `dart:io`.
  WASIPreview3NativeSocketsHost({
    super.table,
    WASIAddressResolver? resolveAddresses,
  }) : super(
         resolveAddresses: resolveAddresses ?? resolveNativeAddresses,
         backend: _NativeSocketsBackend(),
       );
}

final class _NativeSocketsBackend
    implements WASIPreview3SocketsBackend, WASIPreview3SocketOptionsBackend {
  _NativeSocketsBackend()
    : _optionAbi = NativeSocketOptionAbi.forOperatingSystem(
        io.Platform.operatingSystem,
      );

  final Expando<io.Socket> _tcpSockets = Expando<io.Socket>();
  final Expando<_PosixTcpEndpoint> _posixTcpSockets =
      Expando<_PosixTcpEndpoint>();
  final NativeSocketOptionAbi? _optionAbi;

  @override
  bool get supportsTcpSocketOptions => _optionAbi != null;

  @override
  bool get supportsUdpSocketOptions => _optionAbi != null;

  @override
  WASISocketOperation<WASIPreview3TcpBinding> startTcpBind(
    WASIIpSocketAddress localAddress, {
    required BigInt backlog,
  }) {
    try {
      if (!io.Platform.isLinux && !io.Platform.isMacOS) {
        throw UnsupportedError('Explicit TCP bind requires Linux or macOS.');
      }
      nativeInternetAddress(localAddress);
      final endpoint = _PosixTcpEndpoint.bind(localAddress);
      return WASISocketOperation<WASIPreview3TcpBinding>.completed(
        WASISocketResult<WASIPreview3TcpBinding>.ok(_PosixTcpBinding(endpoint)),
      );
    } on Object catch (error) {
      return WASISocketOperation<WASIPreview3TcpBinding>.completed(
        WASISocketResult<WASIPreview3TcpBinding>.error(socketErrorCode(error)),
      );
    }
  }

  @override
  WASISocketOperation<WASIPreview3TcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
    WASIPreview3TcpBinding? binding,
  }) {
    if (binding is _PosixTcpBinding) {
      final endpoint = binding.take();
      return WASISocketOperation<WASIPreview3TcpConnection>.pending(
        _connectPosixTcp(endpoint, remoteAddress),
        disposeValue: (connection) => connection.close(),
        cancel: endpoint.close,
      );
    }
    binding?.close();
    return connectTcp<WASIPreview3TcpConnection>(
      remoteAddress,
      localAddress,
      connect: _createTcpConnection,
      dispose: (connection) => connection.close(),
    );
  }

  @override
  WASISocketOperation<WASITcpListener<WASIPreview3TcpConnection>>
  startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
    WASIPreview3TcpBinding? binding,
  }) {
    try {
      if (binding != null) {
        if (binding is _PosixTcpBinding) {
          final endpoint = binding.take();
          try {
            endpoint.listen(_backlog(backlog));
            return WASISocketOperation<
              WASITcpListener<WASIPreview3TcpConnection>
            >.completed(
              WASISocketResult<WASITcpListener<WASIPreview3TcpConnection>>.ok(
                _PosixTcpListener(endpoint, _createPosixTcpConnection),
              ),
            );
          } on Object {
            endpoint.close();
            rethrow;
          }
        }
        binding.close();
        return WASISocketOperation<
          WASITcpListener<WASIPreview3TcpConnection>
        >.completed(
          const WASISocketResult<
            WASITcpListener<WASIPreview3TcpConnection>
          >.error('invalid-state'),
        );
      }
      final future =
          io.ServerSocket.bind(
            nativeInternetAddress(localAddress),
            localAddress.port,
            backlog: _backlog(backlog),
            v6Only: localAddress.family == WASIIpAddressFamily.ipv6,
          ).then<WASISocketResult<WASITcpListener<WASIPreview3TcpConnection>>>(
            (server) =>
                WASISocketResult<WASITcpListener<WASIPreview3TcpConnection>>.ok(
                  _createTcpListener(server, backlog),
                ),
            onError: (Object error) =>
                WASISocketResult<
                  WASITcpListener<WASIPreview3TcpConnection>
                >.error(socketErrorCode(error)),
          );
      return WASISocketOperation<
        WASITcpListener<WASIPreview3TcpConnection>
      >.pending(future, disposeValue: (listener) => listener.close());
    } on Object catch (error) {
      binding?.close();
      return WASISocketOperation<
        WASITcpListener<WASIPreview3TcpConnection>
      >.completed(
        WASISocketResult<WASITcpListener<WASIPreview3TcpConnection>>.error(
          socketErrorCode(error),
        ),
      );
    }
  }

  @override
  WASISocketOperation<WASIPreview3UdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  ) => bindUdp<WASIPreview3UdpBinding>(
    localAddress,
    _NativeUdpBinding.new,
    (binding) => binding.close(),
  );

  NativeTcpListener<WASIPreview3TcpConnection> _createTcpListener(
    io.ServerSocket server,
    BigInt backlog,
  ) => NativeTcpListener(
    server,
    backlog: _backlog(backlog),
    connect: _createTcpConnection,
    applyOptions: _applyTcpOptionsToConnection,
    dispose: (connection) => connection.close(),
  );

  WASIPreview3TcpConnection _createTcpConnection(io.Socket socket) {
    final connection = _tcpConnection(socket);
    _tcpSockets[connection] = socket;
    return connection;
  }

  WASIPreview3TcpConnection _createPosixTcpConnection(
    _PosixTcpEndpoint endpoint,
  ) {
    try {
      final connection = _posixTcpConnection(endpoint);
      _posixTcpSockets[connection] = endpoint;
      return connection;
    } on Object {
      endpoint.close();
      rethrow;
    }
  }

  Future<WASISocketResult<WASIPreview3TcpConnection>> _connectPosixTcp(
    _PosixTcpEndpoint endpoint,
    WASIIpSocketAddress remoteAddress,
  ) async {
    try {
      await endpoint.connect(remoteAddress);
      return WASISocketResult.ok(_createPosixTcpConnection(endpoint));
    } on Object catch (error) {
      endpoint.close();
      return WASISocketResult.error(socketErrorCode(error));
    }
  }

  void _applyTcpOptionsToConnection(
    WASIPreview3TcpConnection connection,
    WASITcpSocketOptions options,
  ) {
    final socket = _tcpSockets[connection];
    if (socket == null) throw StateError('Unknown native TCP connection.');
    final abi = _optionAbi;
    if (abi == null) throw UnsupportedError('Unsupported socket option ABI.');
    applyNativeTcpSocketOptions(
      socket,
      connection.localAddress.family,
      options,
      abi,
    );
  }

  @override
  String? applyTcpSocketOptions({
    required WASITcpSocketOptions options,
    WASIPreview3TcpConnection? connection,
    WASITcpListener<WASIPreview3TcpConnection>? listener,
  }) {
    if (_optionAbi == null) return 'not-supported';
    try {
      if (connection != null) {
        final endpoint = _posixTcpSockets[connection];
        if (endpoint != null) {
          endpoint.applyOptions(options, _optionAbi!);
        } else {
          _applyTcpOptionsToConnection(connection, options);
        }
      }
      if (listener
          case final NativeTcpListener<WASIPreview3TcpConnection>
              nativeListener) {
        nativeListener.applyOptions(options);
      }
      if (listener case final _PosixTcpListener nativeListener) {
        nativeListener.applyOptions(options, _optionAbi!);
      }
      return null;
    } on Object catch (error) {
      return socketErrorCode(error);
    }
  }

  @override
  String? applyUdpSocketOptions({
    required WASIUdpSocketOptions options,
    WASIPreview3UdpBinding? binding,
  }) {
    final abi = _optionAbi;
    if (abi == null) return 'not-supported';
    try {
      if (binding case final _NativeUdpBinding nativeBinding) {
        nativeBinding.applyOptions(options, abi);
      }
      return null;
    } on Object catch (error) {
      return socketErrorCode(error);
    }
  }
}

WASIPreview3TcpConnection _tcpConnection(io.Socket socket) {
  final incomingDone = Completer<WASISocketResult<void>>();
  late final StreamSubscription<Uint8List> subscription;
  var closed = false;
  var receiveClosed = false;
  var sendClosed = false;

  void completeIncoming(WASISocketResult<void> result) {
    if (!incomingDone.isCompleted) incomingDone.complete(result);
  }

  late final ComponentStream<int> incoming;
  void closeReceive() {
    if (closed || receiveClosed) return;
    receiveClosed = true;
    if (!incoming.writable.isClosed) incoming.writable.close();
    completeIncoming(const WASISocketResult<void>.ok());
    unawaited(subscription.cancel());
  }

  incoming = ComponentStream<int>(
    'native-tcp-${socket.remoteAddress.address}:${socket.remotePort}',
    maxBufferedElements: 65536,
    onDrop: closeReceive,
  );

  subscription = socket.listen(
    (bytes) {
      if (closed || receiveClosed || incoming.writable.isClosed) return;
      subscription.pause();
      _writeAll(incoming.writable, bytes).then(
        (_) {
          if (!closed && !receiveClosed) subscription.resume();
        },
        onError: (Object _) {
          if (!closed && !receiveClosed) {
            closed = true;
            if (!incoming.writable.isClosed) incoming.writable.close();
            socket.destroy();
            completeIncoming(
              const WASISocketResult<void>.error('connection-reset'),
            );
          }
        },
      );
    },
    onError: (Object error) {
      if (closed || receiveClosed) return;
      if (!incoming.writable.isClosed) incoming.writable.close();
      completeIncoming(WASISocketResult<void>.error(socketErrorCode(error)));
    },
    onDone: () {
      if (closed || receiveClosed) return;
      if (!incoming.writable.isClosed) incoming.writable.close();
      completeIncoming(const WASISocketResult<void>.ok());
    },
    cancelOnError: false,
  );

  Future<WASISocketResult<void>> finishSend() async {
    if (closed || sendClosed) {
      return const WASISocketResult<void>.error('invalid-state');
    }
    sendClosed = true;
    try {
      await socket.flush();
      // Socket.close() closes the IOSink/send half. The receive subscription
      // remains alive until the peer closes or the resource is destroyed.
      await socket.close();
      return const WASISocketResult<void>.ok();
    } on Object catch (error) {
      return WASISocketResult<void>.error(socketErrorCode(error));
    }
  }

  void close() {
    if (closed) return;
    closed = true;
    if (!incoming.writable.isClosed) incoming.writable.close();
    completeIncoming(const WASISocketResult<void>.error('connection-aborted'));
    unawaited(subscription.cancel());
    socket.destroy();
  }

  return WASIPreview3TcpConnection(
    incoming: incoming,
    incomingDone: incomingDone.future,
    write: (bytes) async {
      if (closed || sendClosed) {
        return const WASISocketResult<void>.error('connection-broken');
      }
      try {
        socket.add(bytes);
        await socket.flush();
        return const WASISocketResult<void>.ok();
      } on Object catch (error) {
        return WASISocketResult<void>.error(socketErrorCode(error));
      }
    },
    finishSend: finishSend,
    closeReceive: closeReceive,
    localAddress: socketEndpoint(socket.address, socket.port),
    remoteAddress: socketEndpoint(socket.remoteAddress, socket.remotePort),
    close: close,
  );
}

final class _NativeUdpBinding extends NativeDatagramSocket
    implements WASIPreview3UdpBinding {
  _NativeUdpBinding(super.socket);

  void applyOptions(WASIUdpSocketOptions options, NativeSocketOptionAbi abi) {
    applyNativeUdpSocketOptions(socket, localAddress.family, options, abi);
  }

  @override
  Future<WASISocketResult<void>> send(WASIDatagram datagram) async {
    while (true) {
      final result = trySend(datagram);
      if (result.errorCode != 'would-block') return result;
      await waitSend();
    }
  }

  @override
  Future<WASISocketResult<WASIDatagram>> receive() async {
    while (!isClosed) {
      final datagram = read();
      if (datagram != null) return WASISocketResult.ok(datagram);
      await waitReceive();
    }
    return const WASISocketResult.error('invalid-state');
  }
}

Future<void> _writeAll(
  ComponentWritableStream<int> writable,
  List<int> values,
) async {
  var offset = 0;
  while (offset < values.length) {
    final written = await writable.writeWhenAvailable(values.sublist(offset));
    if (written <= 0) {
      throw StateError('WASI component stream write made no progress.');
    }
    offset += written;
  }
}

int _backlog(BigInt value) {
  return value > BigInt.from(_maxTcpBacklog) ? _maxTcpBacklog : value.toInt();
}

const int _maxTcpBacklog = 4096;
