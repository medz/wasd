import 'dart:async';
import 'dart:typed_data';

import '../../component/async_values.dart';
import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/sockets.dart';
import '../component/sockets.dart';
import '../component/values.dart' as wit;

/// WASI 0.3 `wasi:sockets` host imports.
final class WASIPreview3SocketsHost {
  /// Creates a sockets host.
  WASIPreview3SocketsHost({
    ComponentResourceTable? table,
    WASIAddressResolver? resolveAddresses,
    WASISocketsBackend? backend,
  }) : table = table ?? ComponentResourceTable(),
       _resolveAddresses = resolveAddresses ?? localAddresses,
       backend = backend ?? const WASIUnsupportedSocketsBackend();

  /// Shared component resource table.
  final ComponentResourceTable table;

  final WASIAddressResolver _resolveAddresses;

  /// Transport selected by the host's socket grant or supplied by the embedder.
  final WASISocketsBackend backend;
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

  late final _options = SocketOptionBindings(
    backend,
    _tcp,
    _udp,
    _error,
    invalidHandle: 'invalid-state',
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
        _tcp(wit.handle(args.single))?.state == TcpState.listening,
    'wasi:sockets/types@0.3.0.tcp-socket.get-address-family': (args) =>
        socketFamilyData(_requireTcp(wit.handle(args.single)).family),
    'wasi:sockets/types@0.3.0.tcp-socket.set-listen-backlog-size': (args) =>
        _options.setBacklog(args),
    'wasi:sockets/types@0.3.0.tcp-socket.get-keep-alive-enabled': (args) =>
        _options.getTcp(args, TcpOption.keepAliveEnabled),
    'wasi:sockets/types@0.3.0.tcp-socket.set-keep-alive-enabled': (args) =>
        _options.setTcp(args, TcpOption.keepAliveEnabled),
    'wasi:sockets/types@0.3.0.tcp-socket.get-keep-alive-idle-time': (args) =>
        _options.getTcp(args, TcpOption.keepAliveIdle),
    'wasi:sockets/types@0.3.0.tcp-socket.set-keep-alive-idle-time': (args) =>
        _options.setTcp(args, TcpOption.keepAliveIdle),
    'wasi:sockets/types@0.3.0.tcp-socket.get-keep-alive-interval': (args) =>
        _options.getTcp(args, TcpOption.keepAliveInterval),
    'wasi:sockets/types@0.3.0.tcp-socket.set-keep-alive-interval': (args) =>
        _options.setTcp(args, TcpOption.keepAliveInterval),
    'wasi:sockets/types@0.3.0.tcp-socket.get-keep-alive-count': (args) =>
        _options.getTcp(args, TcpOption.keepAliveCount),
    'wasi:sockets/types@0.3.0.tcp-socket.set-keep-alive-count': (args) =>
        _options.setTcp(args, TcpOption.keepAliveCount),
    'wasi:sockets/types@0.3.0.tcp-socket.get-hop-limit': (args) =>
        _options.getTcp(args, TcpOption.hopLimit),
    'wasi:sockets/types@0.3.0.tcp-socket.set-hop-limit': (args) =>
        _options.setTcp(args, TcpOption.hopLimit),
    'wasi:sockets/types@0.3.0.tcp-socket.get-receive-buffer-size': (args) =>
        _options.getTcp(args, TcpOption.receiveBufferSize),
    'wasi:sockets/types@0.3.0.tcp-socket.set-receive-buffer-size': (args) =>
        _options.setTcp(args, TcpOption.receiveBufferSize),
    'wasi:sockets/types@0.3.0.tcp-socket.get-send-buffer-size': (args) =>
        _options.getTcp(args, TcpOption.sendBufferSize),
    'wasi:sockets/types@0.3.0.tcp-socket.set-send-buffer-size': (args) =>
        _options.setTcp(args, TcpOption.sendBufferSize),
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
        _options.getUdp(args, UdpOption.hopLimit),
    'wasi:sockets/types@0.3.0.udp-socket.set-unicast-hop-limit': (args) =>
        _options.setUdp(args, UdpOption.hopLimit),
    'wasi:sockets/types@0.3.0.udp-socket.get-receive-buffer-size': (args) =>
        _options.getUdp(args, UdpOption.receiveBufferSize),
    'wasi:sockets/types@0.3.0.udp-socket.set-receive-buffer-size': (args) =>
        _options.setUdp(args, UdpOption.receiveBufferSize),
    'wasi:sockets/types@0.3.0.udp-socket.get-send-buffer-size': (args) =>
        _options.getUdp(args, UdpOption.sendBufferSize),
    'wasi:sockets/types@0.3.0.udp-socket.set-send-buffer-size': (args) =>
        _options.setUdp(args, UdpOption.sendBufferSize),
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
        socket.state == TcpState.closed ||
        socket.pendingBind != null ||
        socket.pendingListen != null) {
      return _error('invalid-state');
    }
    if (socket.state != TcpState.unbound) return _error('invalid-state');
    final address = socketAddress(addressValue);
    if (address == null || !address.canBindUnicast(socket.family)) {
      return _error('invalid-argument');
    }
    if (address.port != 0 && _reservationInUse(_tcpReservations, address)) {
      return _error('address-in-use');
    }

    final operation = backend.startTcpBind(address);
    final immediate = operation.resultOrNull;
    if (immediate != null) {
      return _completeTcpBind(socket, operation, immediate);
    }
    socket.pendingBind = operation;
    return _finishTcpBind(socket, operation);
  }

  Future<ComponentValueData> _finishTcpBind(
    _TcpSocket socket,
    WASISocketOperation<WASITcpBinding> operation,
  ) async {
    final result = await operation.wait();
    if (socket.state == TcpState.closed || socket.pendingBind != operation) {
      operation.dispose(disposeValue: (binding) => binding.close());
      return _error('invalid-state');
    }
    socket.pendingBind = null;
    return _completeTcpBind(socket, operation, result);
  }

  ComponentValueData _completeTcpBind(
    _TcpSocket socket,
    WASISocketOperation<WASITcpBinding> operation,
    WASISocketResult<WASITcpBinding> result,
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
      ..state = TcpState.bound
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
        (socket.state != TcpState.unbound && socket.state != TcpState.bound) ||
        socket.pendingBind != null ||
        socket.pendingListen != null) {
      return _error('invalid-state');
    }
    final remote = socketAddress(addressValue);
    if (remote == null || !remote.canConnectTcp(socket.family)) {
      return _error('invalid-argument');
    }
    socket.state = TcpState.connecting;

    final operation = backend.startTcpConnect(
      remoteAddress: remote,
      localAddress: socket.localAddress,
      binding: socket.binding,
    );
    socket.binding = null;
    socket.pendingConnect = operation;
    final result = await operation.wait();
    if (socket.state == TcpState.closed || socket.pendingConnect != operation) {
      operation.dispose(disposeValue: (connection) => connection.close());
      return _error('invalid-state');
    }
    socket.pendingConnect = null;
    if (!result.isOk) {
      _releaseTcpReservation(socket);
      socket
        ..state = TcpState.closed
        ..terminalError = result.errorCode;
      return _error(result.errorCode!);
    }
    final connection = result.value!;
    final optionError = socket.applyOptions(backend, connection: connection);
    if (optionError != null) {
      connection.close();
      _releaseTcpReservation(socket);
      socket
        ..state = TcpState.closed
        ..localAddress = null
        ..terminalError = optionError;
      return _error(optionError);
    }
    socket
      ..state = TcpState.connected
      ..connection = connection
      ..connectionReferences = 1
      ..localAddress = connection.localAddress
      ..remoteAddress = connection.remoteAddress;
    return wit.ok();
  }

  FutureOr<ComponentValueData> _tcpListen(int handle) {
    final socket = _tcp(handle);
    if (socket == null ||
        (socket.state != TcpState.unbound && socket.state != TcpState.bound) ||
        socket.pendingBind != null ||
        socket.pendingListen != null) {
      return _error('invalid-state');
    }
    final requested = socket.localAddress ?? _wildcard(socket.family);
    final operation = backend.startTcpListen(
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
    WASISocketOperation<WASITcpListener<WASITcpConnection>> operation,
  ) async {
    final result = await operation.wait();
    if (socket.state == TcpState.closed || socket.pendingListen != operation) {
      operation.dispose(disposeValue: (listener) => listener.close());
      return _error('invalid-state');
    }
    socket.pendingListen = null;
    return _completeTcpListen(handle, socket, operation, result);
  }

  ComponentValueData _completeTcpListen(
    int handle,
    _TcpSocket socket,
    WASISocketOperation<WASITcpListener<WASITcpConnection>> operation,
    WASISocketResult<WASITcpListener<WASITcpConnection>> result,
  ) {
    if (!result.isOk) {
      _releaseTcpReservation(socket);
      socket
        ..state = TcpState.closed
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

    final optionError = socket.applyOptions(backend, listener: listener);
    if (optionError != null) {
      _releaseTcpReservation(socket);
      operation.dispose(disposeValue: (value) => value.close());
      socket
        ..state = TcpState.closed
        ..localAddress = null
        ..terminalError = optionError;
      return _error(optionError);
    }

    final accepted = ComponentStream<int>(
      'wasi-sockets-tcp-listen-$handle',
      maxBufferedElements: boundedTcpBacklog(socket.listenBacklog),
      onReadableDrop: () => _releaseListener(socket),
      onDiscard: _dropAcceptedTcp,
    );
    socket
      ..state = TcpState.listening
      ..listenStream = accepted
      ..listenerReferences = 2
      ..listener = listener
      ..localAddress = listener.localAddress;
    unawaited(_pumpListener(socket, listener, accepted));
    return _okPayload(accepted);
  }

  Future<void> _pumpListener(
    _TcpSocket owner,
    WASITcpListener<WASITcpConnection> listener,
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
          owner.state == TcpState.listening &&
          owner.listener == listener) {
        _releaseTcpReservation(owner);
        owner
          ..state = TcpState.closed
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
        socket.state != TcpState.connected ||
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
      if (socket.state != TcpState.closed ||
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
        socket.state != TcpState.connected ||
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
        final completed = await connection.receive(
          (bytes) => incoming.writable.writeAllWhenAvailable(bytes),
        );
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
    if (address == null || !address.canBindUnicast(socket.family)) {
      return _error('invalid-argument');
    }
    if (address.port != 0 && _reservationInUse(_udpReservations, address)) {
      return _error('address-in-use');
    }
    final operation = backend.startUdpBind(address);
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
    Future<WASIUdpBinding?> pending,
  ) async {
    final binding = await pending;
    if (binding != null) return wit.ok();
    return _error(socket.terminalError ?? 'invalid-state');
  }

  Future<WASIUdpBinding?> _finishUdpBind(
    _UdpSocket socket,
    WASISocketOperation<WASIUdpBinding> operation,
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
    WASISocketOperation<WASIUdpBinding> operation,
    WASISocketResult<WASIUdpBinding> result,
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
    final optionError = socket.applyOptions(backend, binding: binding);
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
    if (address == null ||
        !address.canSendUdp(socket.family) ||
        isIpv4Mapped(address.address)) {
      return _error('invalid-argument');
    }
    if (socket.binding == null) {
      if (socket.pendingBind != null) return _error('invalid-state');
      final started = _startImplicitUdpBind(socket, remote: address);
      if (started != null) return _error(started);
      final binding = socket.binding;
      if (binding == null) {
        return _finishUdpConnect(socket, address, socket.pendingBinding!);
      }
    }
    socket.remoteAddress = address;
    return wit.ok();
  }

  Future<ComponentValueData> _finishUdpConnect(
    _UdpSocket socket,
    WASIIpSocketAddress remote,
    Future<WASIUdpBinding?> pending,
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
    if (remote == null ||
        !remote.canSendUdp(socket.family) ||
        isIpv4Mapped(remote.address)) {
      return _error('invalid-argument');
    }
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
    final datagram = WASIDatagram(data: bytes, remoteAddress: remote);
    while (true) {
      final sent = binding.trySend(datagram);
      if (sent.isOk) return wit.ok();
      if (sent.errorCode == 'would-block') {
        await binding.waitSend();
        continue;
      }
      if (sent.errorCode == 'invalid-state') {
        _terminateUdpBinding(socket, binding, sent.errorCode!);
      }
      return _error(sent.errorCode!);
    }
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
      final received = binding.tryReceive();
      if (!received.isOk) {
        if (received.errorCode == 'invalid-state') {
          _terminateUdpBinding(socket, binding, received.errorCode!);
        }
        return _error(received.errorCode!);
      }
      final datagram = received.value;
      if (datagram == null) {
        await binding.waitReceive();
        continue;
      }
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
    final operation = backend.startUdpBind(requested);
    final immediate = operation.resultOrNull;
    if (immediate != null) {
      return _completeUdpBind(socket, operation, immediate);
    }
    socket.pendingBind = operation;
    socket.pendingBinding = _finishUdpBind(socket, operation);
    return null;
  }

  Future<WASIUdpBinding?> _udpBinding(_UdpSocket socket) async {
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
    WASIUdpBinding binding,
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
    socket.state = TcpState.closed;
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

final class _TcpSocket extends TcpEndpoint {
  _TcpSocket(super.family);

  _TcpSocket.connected(WASITcpConnection connection, _TcpSocket listener)
    : connection = connection,
      connectionReferences = 1,
      super.accepted(listener, connection);

  WASIIpSocketAddress? reservedLocalAddress;
  ComponentStream<int>? listenStream;
  @override
  WASITcpConnection? connection;
  String? terminalError;
  int listenerReferences = 0;
  int connectionReferences = 0;
  void Function()? cancelAbandonedSend;
  bool sendStarted = false;
  bool receiveStarted = false;
}

final class _UdpSocket extends UdpEndpoint {
  _UdpSocket(super.family);

  WASIIpSocketAddress? reservedLocalAddress;
  Future<WASIUdpBinding?>? pendingBinding;
  String? terminalError;
}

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
            reserved.address.isWildcard ||
            address.address.isWildcard),
  );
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
