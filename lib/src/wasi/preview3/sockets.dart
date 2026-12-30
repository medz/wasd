import 'dart:async';
import 'dart:typed_data';

import '../../component/async_values.dart';
import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/sockets.dart';
import '../component/sockets.dart';
import '../component/values.dart' as wit;

/// OS-backed reservation created by `tcp-socket.bind`.
///
/// A backend consumes this reservation when starting `listen` or a bound
/// `connect`. Dropping the owning socket closes an unconsumed reservation.
abstract interface class WASIPreview3TcpBinding {
  /// Address selected by the operating system, including an ephemeral port.
  WASIIpSocketAddress get localAddress;

  /// Releases the reserved endpoint.
  void close();
}

/// Writes one TCP chunk to a connected peer.
typedef WASIPreview3TcpWrite =
    FutureOr<WASISocketResult<void>> Function(Uint8List bytes);

/// Finishes the TCP send half after the guest closes its input stream.
typedef WASIPreview3TcpFinishSend = FutureOr<WASISocketResult<void>> Function();

/// Connected TCP I/O returned by a sockets backend.
final class WASIPreview3TcpConnection {
  /// Creates connected TCP I/O.
  const WASIPreview3TcpConnection({
    required this.incoming,
    required this.incomingDone,
    required this.write,
    required this.finishSend,
    required this.closeReceive,
    required this.localAddress,
    required this.remoteAddress,
    required this.close,
  });

  /// Bytes received from the peer.
  final ComponentStream<int> incoming;

  /// Terminal result for [incoming].
  final Future<WASISocketResult<void>> incomingDone;

  /// Writes one bounded chunk.
  final WASIPreview3TcpWrite write;

  /// Flushes and half-closes the send direction.
  final WASIPreview3TcpFinishSend finishSend;

  /// Closes the receive direction while preserving the send direction.
  final void Function() closeReceive;

  /// Bound local address.
  final WASIIpSocketAddress localAddress;

  /// Connected peer address.
  final WASIIpSocketAddress remoteAddress;

  /// Releases the connection.
  final void Function() close;
}

/// Bound UDP socket returned by a sockets backend.
abstract interface class WASIPreview3UdpBinding {
  /// Bound local address.
  WASIIpSocketAddress get localAddress;

  /// Whether the underlying endpoint has terminated permanently.
  bool get isClosed;

  /// Sends one datagram.
  Future<WASISocketResult<void>> send(WASIDatagram datagram);

  /// Receives one datagram.
  Future<WASISocketResult<WASIDatagram>> receive();

  /// Closes the binding.
  void close();
}

/// Backend used by [WASIPreview3SocketsHost] for network I/O.
abstract interface class WASIPreview3SocketsBackend {
  /// Reserves a TCP endpoint.
  WASISocketOperation<WASIPreview3TcpBinding> startTcpBind(
    WASIIpSocketAddress localAddress, {
    required BigInt backlog,
  });

  /// Connects a TCP endpoint, consuming [binding] when one is supplied.
  WASISocketOperation<WASIPreview3TcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
    WASIPreview3TcpBinding? binding,
  });

  /// Starts a TCP listener, consuming [binding] when one is supplied.
  WASISocketOperation<WASITcpListener<WASIPreview3TcpConnection>>
  startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
    WASIPreview3TcpBinding? binding,
  });

  /// Binds a UDP endpoint.
  WASISocketOperation<WASIPreview3UdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  );
}

/// Optional capability marker for socket options.
///
/// Backends that cannot faithfully apply kernel options should implement this
/// interface and return false instead of accepting an in-memory-only setting.
abstract interface class WASIPreview3SocketOptionsBackend {
  /// Whether TCP option getters and setters are faithfully implemented.
  bool get supportsTcpSocketOptions;

  /// Whether UDP option getters and setters are faithfully implemented.
  bool get supportsUdpSocketOptions;

  /// Applies TCP options to an active connection or listener.
  String? applyTcpSocketOptions({
    required WASITcpSocketOptions options,
    WASIPreview3TcpConnection? connection,
    WASITcpListener<WASIPreview3TcpConnection>? listener,
  });

  /// Applies UDP options to an active binding.
  String? applyUdpSocketOptions({
    required WASIUdpSocketOptions options,
    WASIPreview3UdpBinding? binding,
  });
}

/// Backend that explicitly rejects network access.
final class WASIPreview3UnsupportedSocketsBackend
    implements WASIPreview3SocketsBackend {
  /// Creates an unsupported backend.
  const WASIPreview3UnsupportedSocketsBackend();

  @override
  WASISocketOperation<WASIPreview3TcpBinding> startTcpBind(
    WASIIpSocketAddress localAddress, {
    required BigInt backlog,
  }) => WASISocketOperation<WASIPreview3TcpBinding>.completed(
    const WASISocketResult<WASIPreview3TcpBinding>.error('not-supported'),
  );

  @override
  WASISocketOperation<WASIPreview3TcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
    WASIPreview3TcpBinding? binding,
  }) => WASISocketOperation<WASIPreview3TcpConnection>.completed(
    const WASISocketResult<WASIPreview3TcpConnection>.error('not-supported'),
  );

  @override
  WASISocketOperation<WASITcpListener<WASIPreview3TcpConnection>>
  startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
    WASIPreview3TcpBinding? binding,
  }) =>
      WASISocketOperation<WASITcpListener<WASIPreview3TcpConnection>>.completed(
        const WASISocketResult<
          WASITcpListener<WASIPreview3TcpConnection>
        >.error('not-supported'),
      );

  @override
  WASISocketOperation<WASIPreview3UdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  ) => WASISocketOperation<WASIPreview3UdpBinding>.completed(
    const WASISocketResult<WASIPreview3UdpBinding>.error('not-supported'),
  );
}

/// WASI 0.3 `wasi:sockets` host imports.
base class WASIPreview3SocketsHost {
  /// Creates a sockets host.
  WASIPreview3SocketsHost({
    ComponentResourceTable? table,
    WASIAddressResolver? resolveAddresses,
    WASIPreview3SocketsBackend? backend,
  }) : table = table ?? ComponentResourceTable(),
       _resolveAddresses = resolveAddresses ?? localAddresses,
       _backend = backend ?? const WASIPreview3UnsupportedSocketsBackend();

  /// Shared component resource table.
  final ComponentResourceTable table;

  final WASIAddressResolver _resolveAddresses;
  final WASIPreview3SocketsBackend _backend;
  final Set<WASIIpSocketAddress> _tcpReservations = <WASIIpSocketAddress>{};
  final Set<WASIIpSocketAddress> _udpReservations = <WASIIpSocketAddress>{};

  late final ComponentResourceType<_TcpSocket> _tcpType = table
      .defineType<_TcpSocket>(
        'wasi:sockets/types@0.3.0.tcp-socket',
        onDrop: _dropTcp,
      );
  late final ComponentResourceType<_UdpSocket> _udpType = table
      .defineType<_UdpSocket>(
        'wasi:sockets/types@0.3.0.udp-socket',
        onDrop: _dropUdp,
      );

  /// Stable `wasi:sockets@0.3.0` import callbacks.
  late final Map<String, WitAdapterCallback>
  imports = Map<String, WitAdapterCallback>.unmodifiable({
    'wasi:sockets/types@0.3.0.tcp-socket.create': (args) =>
        _createTcp(args.single),
    'wasi:sockets/types@0.3.0.tcp-socket.bind': (args) =>
        _tcpBind(wit.handle(args[0]), args[1]),
    'wasi:sockets/types@0.3.0.tcp-socket.connect': (args) =>
        _tcpConnect(wit.handle(args[0]), args[1]),
    'wasi:sockets/types@0.3.0.tcp-socket.listen': (args) =>
        _tcpListen(wit.handle(args.single)),
    'wasi:sockets/types@0.3.0.tcp-socket.send': (args) =>
        _tcpSend(wit.handle(args[0]), args[1]),
    'wasi:sockets/types@0.3.0.tcp-socket.receive': (args) =>
        _tcpReceive(wit.handle(args.single)),
    'wasi:sockets/types@0.3.0.tcp-socket.get-local-address': (args) =>
        _tcpLocalAddress(wit.handle(args.single)),
    'wasi:sockets/types@0.3.0.tcp-socket.get-remote-address': (args) =>
        _tcpRemoteAddress(wit.handle(args.single)),
    'wasi:sockets/types@0.3.0.tcp-socket.get-is-listening': (args) =>
        _tcp(wit.handle(args.single))?.state == _TcpState.listening,
    'wasi:sockets/types@0.3.0.tcp-socket.get-address-family': (args) =>
        socketFamilyData(_requireTcp(wit.handle(args.single)).family),
    'wasi:sockets/types@0.3.0.tcp-socket.set-listen-backlog-size': (args) =>
        _tcpSetBacklog(wit.handle(args[0]), wit.u64(args[1])),
    'wasi:sockets/types@0.3.0.tcp-socket.get-keep-alive-enabled': (args) =>
        _tcpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.booleanData(socket.keepAliveEnabled)),
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.set-keep-alive-enabled': (args) =>
        _tcpSetOption(wit.handle(args[0]), (socket) {
          socket.keepAliveEnabled = args[1] as bool;
        }),
    'wasi:sockets/types@0.3.0.tcp-socket.get-keep-alive-idle-time': (args) =>
        _tcpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.integerData(socket.keepAliveIdle)),
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.set-keep-alive-idle-time': (args) =>
        _tcpSetPositiveU64(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.keepAliveIdle = value,
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.get-keep-alive-interval': (args) =>
        _tcpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.integerData(socket.keepAliveInterval)),
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.set-keep-alive-interval': (args) =>
        _tcpSetPositiveU64(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.keepAliveInterval = value,
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.get-keep-alive-count': (args) =>
        _tcpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.integerData(socket.keepAliveCount)),
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.set-keep-alive-count': (args) =>
        _tcpSetPositiveInt(
          wit.handle(args[0]),
          wit.u32(args[1]),
          (socket, value) => socket.keepAliveCount = value,
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.get-hop-limit': (args) => _tcpOption(
      wit.handle(args.single),
      (socket) => wit.ok(wit.integerData(socket.hopLimit)),
    ),
    'wasi:sockets/types@0.3.0.tcp-socket.set-hop-limit': (args) =>
        _tcpSetPositiveInt(
          wit.handle(args[0]),
          wit.u8(args[1]),
          (socket, value) => socket.hopLimit = value,
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.get-receive-buffer-size': (args) =>
        _tcpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.integerData(socket.receiveBufferSize)),
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.set-receive-buffer-size': (args) =>
        _tcpSetPositiveU64(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.receiveBufferSize = value,
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.get-send-buffer-size': (args) =>
        _tcpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.integerData(socket.sendBufferSize)),
        ),
    'wasi:sockets/types@0.3.0.tcp-socket.set-send-buffer-size': (args) =>
        _tcpSetPositiveU64(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.sendBufferSize = value,
        ),
    'wasi:sockets/types@0.3.0.udp-socket.create': (args) =>
        _createUdp(args.single),
    'wasi:sockets/types@0.3.0.udp-socket.bind': (args) =>
        _udpBind(wit.handle(args[0]), args[1]),
    'wasi:sockets/types@0.3.0.udp-socket.connect': (args) =>
        _udpConnect(wit.handle(args[0]), args[1]),
    'wasi:sockets/types@0.3.0.udp-socket.disconnect': (args) =>
        _udpDisconnect(wit.handle(args.single)),
    'wasi:sockets/types@0.3.0.udp-socket.send': (args) =>
        _udpSend(wit.handle(args[0]), args[1], args[2]),
    'wasi:sockets/types@0.3.0.udp-socket.receive': (args) =>
        _udpReceive(wit.handle(args.single)),
    'wasi:sockets/types@0.3.0.udp-socket.get-local-address': (args) =>
        _udpLocalAddress(wit.handle(args.single)),
    'wasi:sockets/types@0.3.0.udp-socket.get-remote-address': (args) =>
        _udpRemoteAddress(wit.handle(args.single)),
    'wasi:sockets/types@0.3.0.udp-socket.get-address-family': (args) =>
        socketFamilyData(_requireUdp(wit.handle(args.single)).family),
    'wasi:sockets/types@0.3.0.udp-socket.get-unicast-hop-limit': (args) =>
        _udpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.integerData(socket.hopLimit)),
        ),
    'wasi:sockets/types@0.3.0.udp-socket.set-unicast-hop-limit': (args) =>
        _udpSetPositiveInt(
          wit.handle(args[0]),
          wit.u8(args[1]),
          (socket, value) => socket.hopLimit = value,
        ),
    'wasi:sockets/types@0.3.0.udp-socket.get-receive-buffer-size': (args) =>
        _udpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.integerData(socket.receiveBufferSize)),
        ),
    'wasi:sockets/types@0.3.0.udp-socket.set-receive-buffer-size': (args) =>
        _udpSetPositiveU64(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.receiveBufferSize = value,
        ),
    'wasi:sockets/types@0.3.0.udp-socket.get-send-buffer-size': (args) =>
        _udpOption(
          wit.handle(args.single),
          (socket) => wit.ok(wit.integerData(socket.sendBufferSize)),
        ),
    'wasi:sockets/types@0.3.0.udp-socket.set-send-buffer-size': (args) =>
        _udpSetPositiveU64(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.sendBufferSize = value,
        ),
    'wasi:sockets/ip-name-lookup@0.3.0.resolve-addresses': (args) =>
        _resolve(args.single as String),
  });

  ComponentValueData _createTcp(Object? familyValue) {
    final family = socketFamily(familyValue);
    if (family == null) return _error('invalid-argument');
    final handle = table.insert<_TcpSocket>(_tcpType, _TcpSocket(family));
    return wit.ok(wit.integerData(handle));
  }

  ComponentValueData _createUdp(Object? familyValue) {
    final family = socketFamily(familyValue);
    if (family == null) return _error('invalid-argument');
    final handle = table.insert<_UdpSocket>(_udpType, _UdpSocket(family));
    return wit.ok(wit.integerData(handle));
  }

  FutureOr<ComponentValueData> _tcpBind(int handle, Object? addressValue) {
    final socket = _tcp(handle);
    if (socket == null ||
        socket.state == _TcpState.closed ||
        socket.pendingBind != null ||
        socket.pendingListen != null) {
      return _error('invalid-state');
    }
    if (socket.state != _TcpState.unbound) return _error('invalid-state');
    final address = socketAddress(addressValue);
    final addressError = _addressError(
      address,
      socket.family,
      local: true,
      requireUnicast: true,
    );
    if (addressError != null) return _error(addressError);
    if (address!.port != 0 && _reservationInUse(_tcpReservations, address)) {
      return _error('address-in-use');
    }

    final operation = _backend.startTcpBind(
      address,
      backlog: socket.listenBacklog,
    );
    final immediate = operation.resultOrNull;
    if (immediate != null) {
      return _completeTcpBind(socket, operation, immediate);
    }
    socket.pendingBind = operation;
    return _finishTcpBind(socket, operation);
  }

  Future<ComponentValueData> _finishTcpBind(
    _TcpSocket socket,
    WASISocketOperation<WASIPreview3TcpBinding> operation,
  ) async {
    final result = await operation.wait();
    if (socket.state == _TcpState.closed || socket.pendingBind != operation) {
      operation.dispose(disposeValue: (binding) => binding.close());
      return _error('invalid-state');
    }
    socket.pendingBind = null;
    return _completeTcpBind(socket, operation, result);
  }

  ComponentValueData _completeTcpBind(
    _TcpSocket socket,
    WASISocketOperation<WASIPreview3TcpBinding> operation,
    WASISocketResult<WASIPreview3TcpBinding> result,
  ) {
    if (!result.isOk) {
      operation.dispose();
      return _error(result.errorCode!);
    }
    final binding = result.value!;
    if (!_reserveTcp(socket, binding.localAddress)) {
      operation.dispose(disposeValue: (value) => value.close());
      return _error('address-in-use');
    }
    socket
      ..state = _TcpState.bound
      ..binding = binding
      ..localAddress = binding.localAddress;
    return wit.ok();
  }

  Future<ComponentValueData> _tcpConnect(
    int handle,
    Object? addressValue,
  ) async {
    final socket = _tcp(handle);
    if (socket == null ||
        (socket.state != _TcpState.unbound &&
            socket.state != _TcpState.bound) ||
        socket.pendingBind != null ||
        socket.pendingListen != null) {
      return _error('invalid-state');
    }
    final remote = socketAddress(addressValue);
    final addressError = _addressError(
      remote,
      socket.family,
      local: false,
      requireUnicast: true,
    );
    if (addressError != null) return _error(addressError);
    socket.state = _TcpState.connecting;

    final operation = _backend.startTcpConnect(
      remoteAddress: remote!,
      localAddress: socket.localAddress,
      binding: socket.binding,
    );
    socket.binding = null;
    socket.pendingConnect = operation;
    final result = await operation.wait();
    if (socket.state == _TcpState.closed ||
        socket.pendingConnect != operation) {
      operation.dispose(disposeValue: (connection) => connection.close());
      return _error('invalid-state');
    }
    socket.pendingConnect = null;
    if (!result.isOk) {
      _releaseTcpReservation(socket);
      socket
        ..state = _TcpState.closed
        ..terminalError = result.errorCode;
      return _error(result.errorCode!);
    }
    final connection = result.value!;
    final optionError = _applyTcpSocketOptions(socket, connection: connection);
    if (optionError != null) {
      connection.close();
      _releaseTcpReservation(socket);
      socket
        ..state = _TcpState.closed
        ..localAddress = null
        ..terminalError = optionError;
      return _error(optionError);
    }
    socket
      ..state = _TcpState.connected
      ..connection = connection
      ..connectionReferences = 1
      ..localAddress = connection.localAddress
      ..remoteAddress = connection.remoteAddress;
    return wit.ok();
  }

  FutureOr<ComponentValueData> _tcpListen(int handle) {
    final socket = _tcp(handle);
    if (socket == null ||
        (socket.state != _TcpState.unbound &&
            socket.state != _TcpState.bound) ||
        socket.pendingBind != null ||
        socket.pendingListen != null) {
      return _error('invalid-state');
    }
    final requested = socket.localAddress ?? _wildcard(socket.family);
    final operation = _backend.startTcpListen(
      localAddress: requested,
      backlog: socket.listenBacklog,
      binding: socket.binding,
    );
    socket.binding = null;
    final immediate = operation.resultOrNull;
    if (immediate != null) {
      return _completeTcpListen(handle, socket, operation, immediate);
    }
    socket.pendingListen = operation;
    return _finishTcpListen(handle, socket, operation);
  }

  Future<ComponentValueData> _finishTcpListen(
    int handle,
    _TcpSocket socket,
    WASISocketOperation<WASITcpListener<WASIPreview3TcpConnection>> operation,
  ) async {
    final result = await operation.wait();
    if (socket.state == _TcpState.closed || socket.pendingListen != operation) {
      operation.dispose(disposeValue: (listener) => listener.close());
      return _error('invalid-state');
    }
    socket.pendingListen = null;
    return _completeTcpListen(handle, socket, operation, result);
  }

  ComponentValueData _completeTcpListen(
    int handle,
    _TcpSocket socket,
    WASISocketOperation<WASITcpListener<WASIPreview3TcpConnection>> operation,
    WASISocketResult<WASITcpListener<WASIPreview3TcpConnection>> result,
  ) {
    if (!result.isOk) {
      _releaseTcpReservation(socket);
      socket
        ..state = _TcpState.closed
        ..localAddress = null
        ..terminalError = result.errorCode;
      operation.dispose();
      return _error(result.errorCode!);
    }
    final listener = result.value!;
    if (!_reserveTcp(socket, listener.localAddress)) {
      operation.dispose(disposeValue: (value) => value.close());
      return _error('address-in-use');
    }

    final optionError = _applyTcpSocketOptions(socket, listener: listener);
    if (optionError != null) {
      _releaseTcpReservation(socket);
      operation.dispose(disposeValue: (value) => value.close());
      socket
        ..state = _TcpState.closed
        ..localAddress = null
        ..terminalError = optionError;
      return _error(optionError);
    }

    final accepted = ComponentStream<int>(
      'wasi-sockets-tcp-listen-$handle',
      maxBufferedElements: _boundedBacklog(socket.listenBacklog),
      onReadableDrop: () => _releaseListener(socket),
      onDiscard: _dropAcceptedTcp,
    );
    socket
      ..state = _TcpState.listening
      ..listenStream = accepted
      ..listenerReferences = 2
      ..listener = listener
      ..localAddress = listener.localAddress;
    unawaited(_pumpListener(socket, listener, accepted));
    return _okPayload(accepted);
  }

  Future<void> _pumpListener(
    _TcpSocket owner,
    WASITcpListener<WASIPreview3TcpConnection> listener,
    ComponentStream<int> accepted,
  ) async {
    String? terminalError;
    try {
      while (!accepted.writable.isClosed) {
        if (!listener.canAccept) await listener.waitAccept();
        final result = listener.accept();
        if (!result.isOk) {
          if (result.errorCode == 'would-block') continue;
          terminalError = result.errorCode;
          break;
        }
        final connection = result.value!;
        final socket = _TcpSocket.connected(connection, owner);
        int handle;
        try {
          handle = table.insert<_TcpSocket>(_tcpType, socket);
        } on Object {
          connection.close();
          terminalError = 'other';
          break;
        }
        try {
          await accepted.writable.writeWhenAvailable(<int>[handle]);
        } on Object {
          try {
            table.drop<_TcpSocket>(_tcpType, handle);
          } on StateError {
            // A closed runtime scope already released the accepted socket.
          }
          break;
        }
      }
    } on Object {
      terminalError = 'other';
    } finally {
      if (!accepted.writable.isClosed) accepted.writable.close();
      if (terminalError != null &&
          owner.state == _TcpState.listening &&
          owner.listener == listener) {
        _releaseTcpReservation(owner);
        owner
          ..state = _TcpState.closed
          ..terminalError = terminalError
          ..localAddress = null
          ..listener = null;
        listener.close();
      }
    }
  }

  ComponentFuture<ComponentValueData> _tcpSend(
    int handle,
    Object? streamValue,
  ) {
    final socket = _tcp(handle);
    final stream = switch (streamValue) {
      ComponentReadableStream<Object?>() => streamValue,
      ComponentStream<Object?>() => streamValue.readable,
      _ => null,
    };
    if (socket == null ||
        socket.state != _TcpState.connected ||
        socket.connection == null ||
        socket.sendStarted ||
        stream == null) {
      final result = ComponentFuture<ComponentValueData>(
        'wasi-sockets-tcp-send-$handle',
      );
      stream?.drop();
      result.writable.complete(_error('invalid-state'));
      return result;
    }
    late final ComponentFuture<ComponentValueData> result;
    void cancelIfAbandoned() {
      if (socket.state != _TcpState.closed ||
          !result.readable.isDropped ||
          stream.isDropped) {
        return;
      }
      result.writable.dispose();
      stream.cancel();
    }

    result = ComponentFuture<ComponentValueData>(
      'wasi-sockets-tcp-send-$handle',
      onReadableDrop: cancelIfAbandoned,
    );
    socket.sendStarted = true;
    socket.connectionReferences++;
    socket.cancelAbandonedSend = cancelIfAbandoned;
    unawaited(_drainTcpSend(socket, stream, result, cancelIfAbandoned));
    return result;
  }

  Future<void> _drainTcpSend(
    _TcpSocket socket,
    ComponentReadableStream<Object?> stream,
    ComponentFuture<ComponentValueData> result,
    void Function() cancelIfAbandoned,
  ) async {
    final connection = socket.connection!;
    try {
      try {
        while (true) {
          final bytes = await stream.readWhenAvailable(65536);
          if (bytes.isEmpty) break;
          final written = await connection.write(
            Uint8List.fromList(bytes.cast<int>()),
          );
          if (!written.isOk) {
            result.writable.complete(_error(written.errorCode!));
            return;
          }
        }
      } on ComponentAsyncEndpointStateError catch (error) {
        if (error.failure != ComponentAsyncEndpointFailure.dropped) {
          rethrow;
        }
      }
      final finished = await connection.finishSend();
      result.writable.complete(
        finished.isOk ? wit.ok() : _error(finished.errorCode!),
      );
    } on Object {
      if (result.writable.canComplete) {
        result.writable.complete(_error('connection-broken'));
      }
    } finally {
      if (identical(socket.cancelAbandonedSend, cancelIfAbandoned)) {
        socket.cancelAbandonedSend = null;
      }
      _releaseConnection(socket);
    }
  }

  List<Object?> _tcpReceive(int handle) {
    final socket = _tcp(handle);
    if (socket == null ||
        socket.state != _TcpState.connected ||
        socket.connection == null ||
        socket.receiveStarted) {
      return _closedTcpReceive(handle, 'invalid-state');
    }
    socket.receiveStarted = true;
    socket.connectionReferences++;
    final connection = socket.connection!;
    var released = false;
    void release() {
      if (released) return;
      released = true;
      _releaseConnection(socket);
    }

    final result = ComponentFuture<ComponentValueData>(
      'wasi-sockets-tcp-receive-result-$handle',
    );
    late final ComponentStream<int> incoming;
    var readHalfDropped = false;
    void dropReadHalf() {
      if (readHalfDropped) return;
      readHalfDropped = true;
      connection.closeReceive();
      if (!incoming.writable.isClosed) incoming.writable.close();
      if (result.writable.canComplete) result.writable.complete(wit.ok());
      release();
    }

    incoming = ComponentStream<int>(
      'wasi-sockets-tcp-receive-$handle',
      maxBufferedElements: 65536,
      onReadableDrop: dropReadHalf,
    );
    unawaited(() async {
      try {
        while (true) {
          final chunk = await connection.incoming.readable.readWhenAvailable(
            65536,
          );
          if (chunk.isEmpty) break;
          await _writeAll(incoming.writable, chunk);
        }
        final completed = await connection.incomingDone;
        if (!incoming.writable.isClosed) incoming.writable.close();
        if (result.writable.canComplete) {
          result.writable.complete(
            completed.isOk ? wit.ok() : _error(completed.errorCode!),
          );
        }
      } on Object {
        if (!incoming.writable.isClosed) incoming.writable.close();
        if (result.writable.canComplete) {
          result.writable.complete(_error('connection-reset'));
        }
      } finally {
        release();
      }
    }());
    return <Object?>[incoming, result];
  }

  List<Object?> _closedTcpReceive(int handle, String error) {
    final stream = ComponentStream<int>(
      'wasi-sockets-tcp-receive-closed-$handle',
    );
    stream.writable.close();
    final result = ComponentFuture<ComponentValueData>(
      'wasi-sockets-tcp-receive-error-$handle',
    );
    result.writable.complete(_error(error));
    return <Object?>[stream, result];
  }

  ComponentValueData _tcpLocalAddress(int handle) {
    final socket = _tcp(handle);
    final address = socket?.localAddress;
    return address == null ? _error('invalid-state') : wit.ok(address.toWit());
  }

  ComponentValueData _tcpRemoteAddress(int handle) {
    final socket = _tcp(handle);
    final address = socket?.remoteAddress;
    return address == null ? _error('invalid-state') : wit.ok(address.toWit());
  }

  ComponentValueData _tcpSetBacklog(int handle, BigInt value) {
    final socket = _tcp(handle);
    if (socket == null ||
        socket.state == _TcpState.closed ||
        socket.state == _TcpState.connecting ||
        socket.state == _TcpState.connected) {
      return _error('invalid-state');
    }
    if (value <= BigInt.zero) return _error('invalid-argument');
    if (socket.state == _TcpState.listening) {
      return _error('not-supported');
    }
    socket.listenBacklog = value;
    return wit.ok();
  }

  ComponentValueData _tcpOption(
    int handle,
    ComponentValueData Function(_TcpSocket socket) callback,
  ) {
    final socket = _tcp(handle);
    if (socket == null || socket.state == _TcpState.closed) {
      return _error('invalid-state');
    }
    final backend = _backend;
    if (backend is WASIPreview3SocketOptionsBackend &&
        !(backend as WASIPreview3SocketOptionsBackend)
            .supportsTcpSocketOptions) {
      return _error('not-supported');
    }
    return callback(socket);
  }

  ComponentValueData _tcpSetOption(
    int handle,
    void Function(_TcpSocket socket) write,
  ) => _tcpOption(handle, (socket) {
    final previous = _tcpSocketOptions(socket);
    write(socket);
    final error = _applyTcpSocketOptions(socket);
    if (error != null) {
      _restoreTcpSocketOptions(socket, previous);
    }
    return error == null ? wit.ok() : _error(error);
  });

  String? _applyTcpSocketOptions(
    _TcpSocket socket, {
    WASIPreview3TcpConnection? connection,
    WASITcpListener<WASIPreview3TcpConnection>? listener,
  }) {
    final backend = _backend;
    if (backend is! WASIPreview3SocketOptionsBackend) return null;
    return (backend as WASIPreview3SocketOptionsBackend).applyTcpSocketOptions(
      options: _tcpSocketOptions(socket),
      connection: connection ?? socket.connection,
      listener: listener ?? socket.listener,
    );
  }

  ComponentValueData _tcpSetPositiveInt(
    int handle,
    int value,
    void Function(_TcpSocket socket, int value) write,
  ) {
    if (value == 0) {
      return _tcpOption(handle, (_) => _error('invalid-argument'));
    }
    return _tcpSetOption(handle, (socket) => write(socket, value));
  }

  ComponentValueData _tcpSetPositiveU64(
    int handle,
    BigInt value,
    void Function(_TcpSocket socket, BigInt value) write,
  ) {
    if (value <= BigInt.zero) {
      return _tcpOption(handle, (_) => _error('invalid-argument'));
    }
    return _tcpSetOption(handle, (socket) => write(socket, value));
  }

  FutureOr<ComponentValueData> _udpBind(int handle, Object? addressValue) {
    final socket = _udp(handle);
    if (socket == null ||
        socket.closed ||
        socket.binding != null ||
        socket.pendingBind != null) {
      return _error('invalid-state');
    }
    final terminalError = socket.terminalError;
    if (terminalError != null) return _error(terminalError);
    final address = socketAddress(addressValue);
    final addressError = _addressError(
      address,
      socket.family,
      local: true,
      requireUnicast: true,
    );
    if (addressError != null) return _error(addressError);
    if (address!.port != 0 && _reservationInUse(_udpReservations, address)) {
      return _error('address-in-use');
    }
    final operation = _backend.startUdpBind(address);
    final immediate = operation.resultOrNull;
    if (immediate != null) {
      final error = _completeUdpBind(socket, operation, immediate);
      return error == null ? wit.ok() : _error(error);
    }
    socket.pendingBind = operation;
    final pending = _finishUdpBind(socket, operation);
    socket.pendingBinding = pending;
    return _finishExplicitUdpBind(socket, pending);
  }

  Future<ComponentValueData> _finishExplicitUdpBind(
    _UdpSocket socket,
    Future<WASIPreview3UdpBinding?> pending,
  ) async {
    final binding = await pending;
    if (binding != null) return wit.ok();
    return _error(socket.terminalError ?? 'invalid-state');
  }

  Future<WASIPreview3UdpBinding?> _finishUdpBind(
    _UdpSocket socket,
    WASISocketOperation<WASIPreview3UdpBinding> operation,
  ) async {
    final result = await operation.wait();
    if (socket.pendingBind != operation || socket.closed) {
      operation.dispose(disposeValue: (binding) => binding.close());
      return null;
    }
    socket.pendingBind = null;
    final error = _completeUdpBind(socket, operation, result);
    return error == null ? socket.binding : null;
  }

  String? _completeUdpBind(
    _UdpSocket socket,
    WASISocketOperation<WASIPreview3UdpBinding> operation,
    WASISocketResult<WASIPreview3UdpBinding> result,
  ) {
    if (!result.isOk) {
      operation.dispose();
      _releaseUdpReservation(socket);
      socket
        ..localAddress = null
        ..terminalError = result.errorCode;
      return result.errorCode;
    }
    final binding = result.value!;
    if (!_reserveUdp(socket, binding.localAddress)) {
      operation.dispose(disposeValue: (value) => value.close());
      socket
        ..localAddress = null
        ..terminalError = 'address-in-use';
      return 'address-in-use';
    }
    final optionError = _applyUdpSocketOptions(socket, binding: binding);
    if (optionError != null) {
      _releaseUdpReservation(socket);
      operation.dispose(disposeValue: (value) => value.close());
      socket
        ..localAddress = null
        ..terminalError = optionError;
      return optionError;
    }
    socket
      ..binding = binding
      ..localAddress = binding.localAddress;
    return null;
  }

  FutureOr<ComponentValueData> _udpConnect(int handle, Object? addressValue) {
    final socket = _udp(handle);
    if (socket == null || socket.closed) return _error('invalid-state');
    final terminalError = socket.terminalError;
    if (terminalError != null) return _error(terminalError);
    final address = socketAddress(addressValue);
    final addressError = _addressError(address, socket.family, local: false);
    if (addressError != null) return _error(addressError);
    if (socket.binding == null) {
      if (socket.pendingBind != null) return _error('invalid-state');
      final started = _startImplicitUdpBind(socket, remote: address);
      if (started != null) return _error(started);
      final binding = socket.binding;
      if (binding == null) {
        return _finishUdpConnect(socket, address!, socket.pendingBinding!);
      }
    }
    socket.remoteAddress = address;
    return wit.ok();
  }

  Future<ComponentValueData> _finishUdpConnect(
    _UdpSocket socket,
    WASIIpSocketAddress remote,
    Future<WASIPreview3UdpBinding?> pending,
  ) async {
    final binding = await pending;
    if (binding == null) {
      return _error(socket.terminalError ?? 'invalid-state');
    }
    socket.remoteAddress = remote;
    return wit.ok();
  }

  ComponentValueData _udpDisconnect(int handle) {
    final socket = _udp(handle);
    if (socket == null || socket.closed || socket.remoteAddress == null) {
      return _error('invalid-state');
    }
    socket.remoteAddress = null;
    return wit.ok();
  }

  Future<ComponentValueData> _udpSend(
    int handle,
    Object? dataValue,
    Object? remoteValue,
  ) async {
    final socket = _udp(handle);
    if (socket == null || socket.closed) return _error('invalid-state');
    final bytes = datagramBytes(dataValue);
    if (bytes == null) return _error('invalid-argument');
    if (bytes.length > 65535) return _error('datagram-too-large');
    final explicitRemote = optionalSocketAddress(remoteValue);
    if (!explicitRemote.valid) return _error('invalid-argument');
    final connected = socket.remoteAddress;
    final remote = explicitRemote.address ?? connected;
    if (remote == null) return _error('invalid-argument');
    final addressError = _addressError(remote, socket.family, local: false);
    if (addressError != null) return _error(addressError);
    if (connected != null &&
        explicitRemote.address != null &&
        remote != connected) {
      return _error('invalid-argument');
    }
    if (socket.binding == null && socket.pendingBind == null) {
      final started = _startImplicitUdpBind(socket, remote: remote);
      if (started != null) return _error(started);
    }
    final binding = await _udpBinding(socket);
    if (binding == null) return _error(socket.terminalError ?? 'invalid-state');
    final sent = await binding.send(
      WASIDatagram(data: bytes, remoteAddress: remote),
    );
    if (!sent.isOk && sent.errorCode == 'invalid-state') {
      _terminateUdpBinding(socket, binding, sent.errorCode!);
    }
    return sent.isOk ? wit.ok() : _error(sent.errorCode!);
  }

  Future<ComponentValueData> _udpReceive(int handle) async {
    final socket = _udp(handle);
    if (socket == null || socket.closed) return _error('invalid-state');
    if (socket.binding == null &&
        socket.pendingBind == null &&
        socket.remoteAddress != null) {
      final started = _startImplicitUdpBind(
        socket,
        remote: socket.remoteAddress,
      );
      if (started != null) return _error(started);
    }
    final binding = await _udpBinding(socket);
    if (binding == null) return _error(socket.terminalError ?? 'invalid-state');
    while (true) {
      final received = await binding.receive();
      if (!received.isOk) {
        if (received.errorCode == 'invalid-state') {
          _terminateUdpBinding(socket, binding, received.errorCode!);
        }
        return _error(received.errorCode!);
      }
      final datagram = received.value!;
      final remote = socket.remoteAddress;
      if (remote != null && datagram.remoteAddress != remote) continue;
      return wit.ok(
        wit.tuple(<ComponentValueData>[
          wit.u8ListData(datagram.data),
          datagram.remoteAddress.toWit(),
        ]),
      );
    }
  }

  String? _startImplicitUdpBind(
    _UdpSocket socket, {
    WASIIpSocketAddress? remote,
  }) {
    final terminalError = socket.terminalError;
    if (terminalError != null) return terminalError;
    final requested = remote != null && _isLoopback(remote.address)
        ? _withPort(remote, 0)
        : _wildcard(socket.family);
    final operation = _backend.startUdpBind(requested);
    final immediate = operation.resultOrNull;
    if (immediate != null) {
      return _completeUdpBind(socket, operation, immediate);
    }
    socket.pendingBind = operation;
    socket.pendingBinding = _finishUdpBind(socket, operation);
    return null;
  }

  Future<WASIPreview3UdpBinding?> _udpBinding(_UdpSocket socket) async {
    final existing = socket.binding;
    if (existing != null) {
      if (existing.isClosed) {
        _terminateUdpBinding(socket, existing, 'invalid-state');
        return null;
      }
      return existing;
    }
    final pending = socket.pendingBinding;
    return pending == null ? null : await pending;
  }

  void _terminateUdpBinding(
    _UdpSocket socket,
    WASIPreview3UdpBinding binding,
    String error,
  ) {
    if (socket.binding != binding) return;
    _releaseUdpReservation(socket);
    socket
      ..binding = null
      ..localAddress = null
      ..terminalError = error;
    binding.close();
  }

  ComponentValueData _udpLocalAddress(int handle) {
    final socket = _udp(handle);
    final binding = socket?.binding;
    if (socket != null && binding != null && binding.isClosed) {
      _terminateUdpBinding(socket, binding, 'invalid-state');
    }
    final address = socket?.localAddress;
    return address == null ? _error('invalid-state') : wit.ok(address.toWit());
  }

  ComponentValueData _udpRemoteAddress(int handle) {
    final address = _udp(handle)?.remoteAddress;
    return address == null ? _error('invalid-state') : wit.ok(address.toWit());
  }

  ComponentValueData _udpOption(
    int handle,
    ComponentValueData Function(_UdpSocket socket) callback,
  ) {
    final socket = _udp(handle);
    if (socket == null || socket.closed) return _error('invalid-state');
    final backend = _backend;
    if (backend is WASIPreview3SocketOptionsBackend &&
        !(backend as WASIPreview3SocketOptionsBackend)
            .supportsUdpSocketOptions) {
      return _error('not-supported');
    }
    return callback(socket);
  }

  ComponentValueData _udpSetOption(
    int handle,
    void Function(_UdpSocket socket) write,
  ) => _udpOption(handle, (socket) {
    final previous = _udpSocketOptions(socket);
    write(socket);
    final error = _applyUdpSocketOptions(socket);
    if (error != null) {
      _restoreUdpSocketOptions(socket, previous);
    }
    return error == null ? wit.ok() : _error(error);
  });

  String? _applyUdpSocketOptions(
    _UdpSocket socket, {
    WASIPreview3UdpBinding? binding,
  }) {
    final backend = _backend;
    if (backend is! WASIPreview3SocketOptionsBackend) return null;
    return (backend as WASIPreview3SocketOptionsBackend).applyUdpSocketOptions(
      options: _udpSocketOptions(socket),
      binding: binding ?? socket.binding,
    );
  }

  ComponentValueData _udpSetPositiveInt(
    int handle,
    int value,
    void Function(_UdpSocket socket, int value) write,
  ) {
    if (value == 0) {
      return _udpOption(handle, (_) => _error('invalid-argument'));
    }
    return _udpSetOption(handle, (socket) => write(socket, value));
  }

  ComponentValueData _udpSetPositiveU64(
    int handle,
    BigInt value,
    void Function(_UdpSocket socket, BigInt value) write,
  ) {
    if (value <= BigInt.zero) {
      return _udpOption(handle, (_) => _error('invalid-argument'));
    }
    return _udpSetOption(handle, (socket) => write(socket, value));
  }

  Future<ComponentValueData> _resolve(String name) async {
    final literal = WASIIpAddress.parse(name);
    final query = literal == null ? asciiDomainName(name) : null;
    if (literal == null && query == null) return _dnsError('invalid-argument');
    try {
      final addresses = literal == null
          ? await _resolveAddresses(query!)
          : <WASIIpAddress>[literal];
      final filtered = <WASIIpAddress>[
        for (final address in addresses)
          if (!isIpv4Mapped(address)) address,
      ];
      if (filtered.isEmpty) return _dnsError('name-unresolvable');
      return wit.ok(
        wit.list(<ComponentValueData>[
          for (final address in filtered) address.toWit(),
        ]),
      );
    } on WASIAddressResolverError catch (error) {
      return _dnsError(error.errorCode);
    } on Object {
      return _dnsError('permanent-resolver-failure');
    }
  }

  void _dropTcp(_TcpSocket socket) {
    socket.state = _TcpState.closed;
    socket.cancelAbandonedSend?.call();
    _releaseTcpReservation(socket);
    socket.pendingBind?.dispose(disposeValue: (binding) => binding.close());
    socket.pendingListen?.dispose(disposeValue: (listener) => listener.close());
    socket.pendingConnect?.dispose(
      disposeValue: (connection) => connection.close(),
    );
    socket.binding?.close();
    _releaseListener(socket);
    _releaseConnection(socket);
  }

  void _releaseListener(_TcpSocket socket) {
    if (socket.listenerReferences == 0) return;
    socket.listenerReferences--;
    if (socket.listenerReferences == 0) {
      socket.listener?.close();
    }
  }

  void _releaseConnection(_TcpSocket socket) {
    if (socket.connectionReferences == 0) return;
    socket.connectionReferences--;
    if (socket.connectionReferences == 0) socket.connection?.close();
  }

  void _dropAcceptedTcp(int handle) {
    try {
      table.drop<_TcpSocket>(_tcpType, handle);
    } on StateError {
      // A closed runtime scope already released the accepted socket.
    }
  }

  void _dropUdp(_UdpSocket socket) {
    if (socket.closed) return;
    socket.closed = true;
    _releaseUdpReservation(socket);
    socket.pendingBind?.dispose(disposeValue: (binding) => binding.close());
    socket.binding?.close();
  }

  _TcpSocket? _tcp(int handle) {
    try {
      return table.get<_TcpSocket>(_tcpType, handle);
    } on StateError {
      return null;
    }
  }

  _TcpSocket _requireTcp(int handle) => table.get<_TcpSocket>(_tcpType, handle);

  _UdpSocket? _udp(int handle) {
    try {
      return table.get<_UdpSocket>(_udpType, handle);
    } on StateError {
      return null;
    }
  }

  _UdpSocket _requireUdp(int handle) => table.get<_UdpSocket>(_udpType, handle);

  bool _reserveTcp(_TcpSocket socket, WASIIpSocketAddress address) {
    if (socket.reservedLocalAddress == address) return true;
    if (address.port == 0) return true;
    if (_reservationInUse(_tcpReservations, address)) return false;
    _tcpReservations.add(address);
    socket.reservedLocalAddress = address;
    return true;
  }

  bool _reserveUdp(_UdpSocket socket, WASIIpSocketAddress address) {
    if (socket.reservedLocalAddress == address) return true;
    if (address.port == 0) return true;
    if (_reservationInUse(_udpReservations, address)) return false;
    _udpReservations.add(address);
    socket.reservedLocalAddress = address;
    return true;
  }

  void _releaseTcpReservation(_TcpSocket socket) {
    final address = socket.reservedLocalAddress;
    if (address == null) return;
    _tcpReservations.remove(address);
    socket.reservedLocalAddress = null;
  }

  void _releaseUdpReservation(_UdpSocket socket) {
    final address = socket.reservedLocalAddress;
    if (address == null) return;
    _udpReservations.remove(address);
    socket.reservedLocalAddress = null;
  }
}

WASITcpSocketOptions _tcpSocketOptions(_TcpSocket socket) =>
    WASITcpSocketOptions(
      keepAliveEnabled: socket.keepAliveEnabled,
      keepAliveIdle: socket.keepAliveIdle,
      keepAliveInterval: socket.keepAliveInterval,
      keepAliveCount: socket.keepAliveCount,
      hopLimit: socket.hopLimit,
      receiveBufferSize: socket.receiveBufferSize,
      sendBufferSize: socket.sendBufferSize,
    );

void _restoreTcpSocketOptions(_TcpSocket socket, WASITcpSocketOptions options) {
  socket
    ..keepAliveEnabled = options.keepAliveEnabled
    ..keepAliveIdle = options.keepAliveIdle
    ..keepAliveInterval = options.keepAliveInterval
    ..keepAliveCount = options.keepAliveCount
    ..hopLimit = options.hopLimit
    ..receiveBufferSize = options.receiveBufferSize
    ..sendBufferSize = options.sendBufferSize;
}

WASIUdpSocketOptions _udpSocketOptions(_UdpSocket socket) =>
    WASIUdpSocketOptions(
      hopLimit: socket.hopLimit,
      receiveBufferSize: socket.receiveBufferSize,
      sendBufferSize: socket.sendBufferSize,
    );

void _restoreUdpSocketOptions(_UdpSocket socket, WASIUdpSocketOptions options) {
  socket
    ..hopLimit = options.hopLimit
    ..receiveBufferSize = options.receiveBufferSize
    ..sendBufferSize = options.sendBufferSize;
}

enum _TcpState { unbound, bound, connecting, connected, listening, closed }

final class _TcpSocket {
  _TcpSocket(this.family);

  _TcpSocket.connected(
    WASIPreview3TcpConnection connection,
    _TcpSocket listener,
  ) : family = connection.localAddress.family,
      state = _TcpState.connected,
      connection = connection,
      connectionReferences = 1,
      localAddress = connection.localAddress,
      remoteAddress = connection.remoteAddress,
      listenBacklog = listener.listenBacklog,
      keepAliveEnabled = listener.keepAliveEnabled,
      keepAliveIdle = listener.keepAliveIdle,
      keepAliveInterval = listener.keepAliveInterval,
      keepAliveCount = listener.keepAliveCount,
      hopLimit = listener.hopLimit,
      receiveBufferSize = listener.receiveBufferSize,
      sendBufferSize = listener.sendBufferSize;

  final WASIIpAddressFamily family;
  _TcpState state = _TcpState.unbound;
  WASIIpSocketAddress? localAddress;
  WASIIpSocketAddress? reservedLocalAddress;
  WASIIpSocketAddress? remoteAddress;
  WASISocketOperation<WASIPreview3TcpBinding>? pendingBind;
  WASISocketOperation<WASITcpListener<WASIPreview3TcpConnection>>?
  pendingListen;
  WASISocketOperation<WASIPreview3TcpConnection>? pendingConnect;
  WASIPreview3TcpBinding? binding;
  WASITcpListener<WASIPreview3TcpConnection>? listener;
  ComponentStream<int>? listenStream;
  WASIPreview3TcpConnection? connection;
  String? terminalError;
  int listenerReferences = 0;
  int connectionReferences = 0;
  void Function()? cancelAbandonedSend;
  bool sendStarted = false;
  bool receiveStarted = false;
  BigInt listenBacklog = BigInt.from(128);
  bool keepAliveEnabled = false;
  BigInt keepAliveIdle = BigInt.from(7200000000000);
  BigInt keepAliveInterval = BigInt.from(75000000000);
  int keepAliveCount = 9;
  int hopLimit = 64;
  BigInt receiveBufferSize = BigInt.from(65536);
  BigInt sendBufferSize = BigInt.from(65536);
}

final class _UdpSocket {
  _UdpSocket(this.family);

  final WASIIpAddressFamily family;
  WASIIpSocketAddress? localAddress;
  WASIIpSocketAddress? reservedLocalAddress;
  WASIIpSocketAddress? remoteAddress;
  WASISocketOperation<WASIPreview3UdpBinding>? pendingBind;
  Future<WASIPreview3UdpBinding?>? pendingBinding;
  WASIPreview3UdpBinding? binding;
  String? terminalError;
  bool closed = false;
  int hopLimit = 64;
  BigInt receiveBufferSize = BigInt.from(65536);
  BigInt sendBufferSize = BigInt.from(65536);
}

String? _addressError(
  WASIIpSocketAddress? address,
  WASIIpAddressFamily family, {
  required bool local,
  bool requireUnicast = false,
}) {
  if (address == null || address.family != family) return 'invalid-argument';
  if (isIpv4Mapped(address.address)) return 'invalid-argument';
  if (requireUnicast &&
      !_isWildcard(address.address) &&
      !_isUnicast(address.address)) {
    return 'invalid-argument';
  }
  if (!local && (_isWildcard(address.address) || address.port == 0)) {
    return 'invalid-argument';
  }
  return null;
}

bool _isWildcard(WASIIpAddress address) =>
    address.parts.every((part) => part == 0);

bool _isLoopback(WASIIpAddress address) {
  final parts = address.parts;
  if (address.family == WASIIpAddressFamily.ipv4) {
    return parts[0] == 127;
  }
  return parts.take(parts.length - 1).every((part) => part == 0) &&
      parts.last == 1;
}

WASIIpSocketAddress _withPort(WASIIpSocketAddress address, int port) {
  final parts = address.address.parts;
  return address.family == WASIIpAddressFamily.ipv4
      ? WASIIpSocketAddress.ipv4(
          port: port,
          a: parts[0],
          b: parts[1],
          c: parts[2],
          d: parts[3],
        )
      : WASIIpSocketAddress.ipv6(
          port: port,
          a: parts[0],
          b: parts[1],
          c: parts[2],
          d: parts[3],
          e: parts[4],
          f: parts[5],
          g: parts[6],
          h: parts[7],
          flowInfo: address.flowInfo,
          scopeId: address.scopeId,
        );
}

bool _reservationInUse(
  Set<WASIIpSocketAddress> reservations,
  WASIIpSocketAddress address,
) {
  return reservations.any(
    (reserved) =>
        reserved.family == address.family &&
        reserved.port == address.port &&
        (reserved.address == address.address ||
            _isWildcard(reserved.address) ||
            _isWildcard(address.address)),
  );
}

bool _isUnicast(WASIIpAddress address) {
  final parts = address.parts;
  if (address.family == WASIIpAddressFamily.ipv4) {
    final first = parts[0];
    return first != 0 && first < 224 && !parts.every((part) => part == 0xff);
  }
  return (parts[0] & 0xff00) != 0xff00;
}

WASIIpSocketAddress _wildcard(WASIIpAddressFamily family) {
  return family == WASIIpAddressFamily.ipv4
      ? WASIIpSocketAddress.ipv4(port: 0, a: 0, b: 0, c: 0, d: 0)
      : WASIIpSocketAddress.ipv6(
          port: 0,
          a: 0,
          b: 0,
          c: 0,
          d: 0,
          e: 0,
          f: 0,
          g: 0,
          h: 0,
        );
}

ComponentValueData _okPayload(Object value) {
  return ComponentValueData(
    kind: ComponentValueDataKind.result,
    rawBytes: Uint8List(0),
    index: 0,
    label: 'ok',
    isOk: true,
    associatedPayload: value,
  );
}

ComponentValueData _error(String code) => _resultError(
  _socketErrorCodes.contains(code) ? code : 'other',
  otherMessage: _socketErrorCodes.contains(code) ? null : code,
);

ComponentValueData _dnsError(String code) => _resultError(
  _dnsErrorCodes.contains(code) ? code : 'other',
  otherMessage: _dnsErrorCodes.contains(code) ? null : code,
);

ComponentValueData _resultError(String code, {String? otherMessage}) {
  final payload = code == 'other'
      ? (otherMessage == null
            ? wit.none()
            : wit.some(wit.stringData(otherMessage)))
      : null;
  return ComponentValueData(
    kind: ComponentValueDataKind.result,
    rawBytes: Uint8List(0),
    index: 1,
    label: 'error',
    isOk: false,
    associatedValue: _variant(code, payload),
  );
}

ComponentValueData _variant(String label, [ComponentValueData? value]) =>
    ComponentValueData(
      kind: ComponentValueDataKind.variant,
      rawBytes: Uint8List(0),
      label: label,
      associatedValue: value,
    );

int _boundedBacklog(BigInt backlog) {
  const max = 4096;
  return backlog > BigInt.from(max) ? max : backlog.toInt();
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

const Set<String> _socketErrorCodes = <String>{
  'access-denied',
  'not-supported',
  'invalid-argument',
  'out-of-memory',
  'timeout',
  'invalid-state',
  'address-not-bindable',
  'address-in-use',
  'remote-unreachable',
  'connection-refused',
  'connection-broken',
  'connection-reset',
  'connection-aborted',
  'datagram-too-large',
  'other',
};

const Set<String> _dnsErrorCodes = <String>{
  'access-denied',
  'invalid-argument',
  'name-unresolvable',
  'temporary-resolver-failure',
  'permanent-resolver-failure',
  'other',
};

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview3SocketsResourceTypes on WASIPreview3SocketsHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'tcp-socket' => _tcpType,
        'udp-socket' => _udpType,
        _ => null,
      };
}
