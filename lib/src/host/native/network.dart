import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io' as io;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../sockets.dart';
import 'socket_options.dart';
import 'sockets.dart';

part 'tcp_posix.dart';

/// Native byte transports for asynchronous WASI networking.
final class NativeSocketsBackend
    implements WASISocketsBackend, WASISocketOptionsBackend {
  /// Uses the platform socket option ABI.
  NativeSocketsBackend()
    : _optionAbi = NativeSocketOptionAbi.forOperatingSystem(
        io.Platform.operatingSystem,
      );

  final NativeSocketOptionAbi? _optionAbi;

  @override
  bool get supportsTcpSocketOptions => _optionAbi != null;

  @override
  bool get supportsUdpSocketOptions => _optionAbi != null;

  @override
  WASISocketOperation<WASITcpBinding> startTcpBind(
    WASIIpSocketAddress localAddress,
  ) {
    try {
      if (!io.Platform.isLinux && !io.Platform.isMacOS) {
        throw UnsupportedError('Explicit TCP bind requires Linux or macOS.');
      }
      final binding = _PosixTcpEndpoint.bind(localAddress);
      return WASISocketOperation.completed(WASISocketResult.ok(binding));
    } on Object catch (error) {
      return WASISocketOperation.completed(
        WASISocketResult.error(socketErrorCode(error)),
      );
    }
  }

  @override
  WASISocketOperation<WASITcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
    WASITcpBinding? binding,
  }) {
    if (binding is _PosixTcpBinding) {
      final endpoint = binding.take();
      return WASISocketOperation<WASITcpConnection>.pending(
        _connectPosixTcp(endpoint, remoteAddress),
        disposeValue: (connection) => connection.close(),
        cancel: endpoint.close,
      );
    }
    if (binding != null) {
      binding.close();
      return WASISocketOperation.completed(
        const WASISocketResult.error('invalid-state'),
      );
    }
    return connectTcp<WASITcpConnection>(
      remoteAddress,
      localAddress,
      connect: _SocketConnection.new,
      dispose: (connection) => connection.close(),
    );
  }

  @override
  WASISocketOperation<WASITcpListener<WASITcpConnection>> startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
    WASITcpBinding? binding,
  }) {
    final limit = boundedTcpBacklog(backlog);
    if (binding == null) {
      return startSocketOperation(() async {
        final server = await io.ServerSocket.bind(
          nativeInternetAddress(localAddress),
          localAddress.port,
          backlog: limit,
          v6Only: localAddress.family == WASIIpAddressFamily.ipv6,
        );
        return NativeTcpListener<WASITcpConnection>(
          server,
          backlog: limit,
          connect: _SocketConnection.new,
          applyOptions: _applyTcpOptionsToConnection,
          dispose: (connection) => connection.close(),
        );
      }, dispose: (listener) => listener.close());
    }
    if (binding is! _PosixTcpBinding) {
      binding.close();
      return WASISocketOperation.completed(
        const WASISocketResult.error('invalid-state'),
      );
    }
    final endpoint = binding.take();
    try {
      endpoint.listen(limit);
      return WASISocketOperation.completed(
        WASISocketResult.ok(_PosixTcpListener(endpoint)),
      );
    } on Object catch (error) {
      endpoint.close();
      return WASISocketOperation.completed(
        WASISocketResult.error(socketErrorCode(error)),
      );
    }
  }

  @override
  WASISocketOperation<WASIUdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  ) => bindUdp<WASIUdpBinding>(
    localAddress,
    _NativeUdpBinding.new,
    (binding) => binding.close(),
  );

  Future<WASISocketResult<WASITcpConnection>> _connectPosixTcp(
    _PosixTcpEndpoint endpoint,
    WASIIpSocketAddress remoteAddress,
  ) async {
    try {
      await endpoint.connect(remoteAddress);
      return WASISocketResult.ok(endpoint);
    } on Object catch (error) {
      endpoint.close();
      return WASISocketResult.error(socketErrorCode(error));
    }
  }

  void _applyTcpOptionsToConnection(
    WASITcpConnection connection,
    WASITcpSocketOptions options,
  ) {
    final abi = _optionAbi!;
    switch (connection) {
      case _SocketConnection():
        applyNativeTcpSocketOptions(
          connection.setOption,
          connection.localAddress.family,
          options,
          abi,
        );
      case _PosixTcpEndpoint():
        connection.applyOptions(options, abi);
      default:
        throw StateError('Unknown native TCP connection.');
    }
  }

  @override
  String? applyTcpSocketOptions({
    required WASITcpSocketOptions options,
    WASITcpConnection? connection,
    WASITcpListener<WASITcpConnection>? listener,
  }) {
    if (_optionAbi == null) return 'not-supported';
    try {
      if (connection != null) {
        _applyTcpOptionsToConnection(connection, options);
      }
      if (listener
          case final NativeTcpListener<WASITcpConnection> nativeListener) {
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
    WASIUdpBinding? binding,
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

final class _SocketConnection implements WASITcpConnection {
  _SocketConnection(this._socket)
    : localAddress = socketEndpoint(_socket.address, _socket.port),
      remoteAddress = socketEndpoint(_socket.remoteAddress, _socket.remotePort);

  final io.Socket _socket;

  @override
  final WASIIpSocketAddress localAddress;
  @override
  final WASIIpSocketAddress remoteAddress;

  late final _incoming = StreamIterator<Uint8List>(_socket);
  bool _closed = false;
  bool _sendClosed = false;
  bool _receiveClosed = false;

  void setOption(int level, int option, int value) =>
      _socket.setRawOption(io.RawSocketOption.fromInt(level, option, value));

  @override
  Future<WASISocketResult<void>> receive(
    Future<void> Function(Uint8List) accept,
  ) async {
    try {
      while (!_receiveClosed && await _incoming.moveNext()) {
        await accept(_incoming.current);
      }
      return _closed
          ? const WASISocketResult.error('connection-aborted')
          : const WASISocketResult.ok();
    } on Object catch (error) {
      return WASISocketResult.error(socketErrorCode(error));
    } finally {
      closeReceive();
    }
  }

  @override
  void closeReceive() {
    if (_receiveClosed) return;
    _receiveClosed = true;
    unawaited(_incoming.cancel());
  }

  @override
  Future<WASISocketResult<void>> write(Uint8List bytes) async {
    if (_closed || _sendClosed) {
      return const WASISocketResult.error('connection-broken');
    }
    try {
      _socket.add(bytes);
      await _socket.flush();
      return const WASISocketResult.ok();
    } on Object catch (error) {
      return WASISocketResult.error(socketErrorCode(error));
    }
  }

  @override
  Future<WASISocketResult<void>> finishSend() async {
    if (_closed || _sendClosed) {
      return const WASISocketResult.error('invalid-state');
    }
    _sendClosed = true;
    try {
      await _socket.flush();
      // Closing the sink preserves the receive half.
      await _socket.close();
      return const WASISocketResult.ok();
    } on Object catch (error) {
      return WASISocketResult.error(socketErrorCode(error));
    }
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    closeReceive();
    _socket.destroy();
  }
}

final class _NativeUdpBinding extends NativeDatagramSocket
    implements WASIUdpBinding {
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
