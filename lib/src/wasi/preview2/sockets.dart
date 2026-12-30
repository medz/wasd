import 'dart:async';

import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/sockets.dart';
import '../component/sockets.dart';
import '../component/values.dart' as wit;
import 'io.dart';
import 'poll.dart';

/// Connected TCP streams returned by a sockets backend.
final class WASIPreview2TcpConnection {
  /// Creates a TCP connection model.
  const WASIPreview2TcpConnection({
    required this.inputStream,
    required this.outputStream,
    required this.localAddress,
    required this.remoteAddress,
    this.close,
    this.shutdown,
    this.dispose,
  });

  /// Input bytes received from the peer.
  final WASIPreview2InputStream inputStream;

  /// Output bytes written to the peer.
  final WASIPreview2OutputStream outputStream;

  /// Local socket address.
  final WASIIpSocketAddress localAddress;

  /// Remote socket address.
  final WASIIpSocketAddress remoteAddress;

  /// Optional close hook.
  final void Function(String shutdownType)? close;

  /// Optional shutdown hook which returns a WASI socket error label.
  final String? Function(String shutdownType)? shutdown;

  /// Optional hook used when the owning socket resource is dropped.
  final void Function()? dispose;
}

/// Optional backend capability marker for socket options.
///
/// Backends which implement this interface can explicitly reject options that
/// their underlying platform API cannot faithfully apply. Backends which do
/// not implement it retain the portable in-memory option model.
abstract interface class WASIPreview2SocketOptionsBackend {
  /// Whether TCP socket option getters and setters are implemented.
  bool get supportsTcpSocketOptions;

  /// Whether UDP socket option getters and setters are implemented.
  bool get supportsUdpSocketOptions;
}

/// Bound UDP socket returned by a sockets backend.
abstract interface class WASIPreview2UdpBinding {
  /// Bound local address.
  WASIIpSocketAddress get localAddress;

  /// Max datagrams accepted by one `send` call.
  BigInt get sendCapacity;

  /// Whether a receive operation can make progress.
  bool get canReceive;

  /// Whether a send operation can make progress.
  bool get canSend;

  /// Completes when receive may make progress.
  Future<void> waitReceive();

  /// Completes when send may make progress.
  Future<void> waitSend();

  /// Receives up to [maxResults] datagrams.
  WASISocketResult<List<WASIDatagram>> receive(BigInt maxResults);

  /// Attempts one datagram or reports would-block if the permit expired.
  WASISocketResult<void> send(WASIDatagram datagram);

  /// Closes the binding.
  void close();
}

/// Backend used by [WASIPreview2SocketsHost] for real socket I/O.
abstract interface class WASIPreview2SocketsBackend {
  /// Starts TCP bind.
  WASISocketOperation<WASIIpSocketAddress> startTcpBind(
    WASIIpSocketAddress localAddress,
  );

  /// Starts TCP connect.
  WASISocketOperation<WASIPreview2TcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
  });

  /// Starts TCP listen.
  WASISocketOperation<WASITcpListener<WASIPreview2TcpConnection>>
  startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
  });

  /// Starts UDP bind.
  WASISocketOperation<WASIPreview2UdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  );
}

/// Backend that reports unsupported for OS socket operations.
final class WASIPreview2UnsupportedSocketsBackend
    implements WASIPreview2SocketsBackend {
  /// Creates the default unsupported sockets backend.
  const WASIPreview2UnsupportedSocketsBackend();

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
  }) {
    return WASISocketOperation<WASIPreview2TcpConnection>.completed(
      const WASISocketResult<WASIPreview2TcpConnection>.error('not-supported'),
    );
  }

  @override
  WASISocketOperation<WASITcpListener<WASIPreview2TcpConnection>>
  startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
  }) {
    return WASISocketOperation<
      WASITcpListener<WASIPreview2TcpConnection>
    >.completed(
      const WASISocketResult<WASITcpListener<WASIPreview2TcpConnection>>.error(
        'not-supported',
      ),
    );
  }

  @override
  WASISocketOperation<WASIPreview2UdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  ) {
    return WASISocketOperation<WASIPreview2UdpBinding>.completed(
      const WASISocketResult<WASIPreview2UdpBinding>.error('not-supported'),
    );
  }
}

/// WASI 0.2 `wasi:sockets` host imports.
base class WASIPreview2SocketsHost {
  /// Creates a sockets host backed by [table] or [pollHost].
  WASIPreview2SocketsHost({
    ComponentResourceTable? table,
    WASIPreview2PollHost? pollHost,
    WASIPreview2StreamsHost? streamsHost,
    WASIAddressResolver? resolveAddresses,
    WASIPreview2SocketsBackend? backend,
  }) : this._resolved(
         _resolveSocketsHostParts(table, pollHost, streamsHost),
         resolveAddresses: resolveAddresses,
         backend: backend,
       );

  WASIPreview2SocketsHost._resolved(
    _ResolvedSocketsHostParts parts, {
    WASIAddressResolver? resolveAddresses,
    WASIPreview2SocketsBackend? backend,
  }) : this._(
         table: parts.table,
         pollHost: parts.pollHost,
         streamsHost: parts.streamsHost,
         resolveAddresses: resolveAddresses ?? localAddresses,
         backend: backend ?? const WASIPreview2UnsupportedSocketsBackend(),
       );

  WASIPreview2SocketsHost._({
    required this.table,
    required this.pollHost,
    required this.streamsHost,
    required WASIAddressResolver resolveAddresses,
    required WASIPreview2SocketsBackend backend,
  }) : _resolveAddresses = resolveAddresses,
       _backend = backend;

  /// Component resource table that owns sockets resources.
  final ComponentResourceTable table;

  /// Poll host used by sockets `subscribe` operations.
  final WASIPreview2PollHost pollHost;

  /// Streams host used by connected TCP streams.
  final WASIPreview2StreamsHost streamsHost;

  final WASIAddressResolver _resolveAddresses;
  final WASIPreview2SocketsBackend _backend;

  late final ComponentResourceType<_WASIPreview2Network> _networkType = table
      .defineType<_WASIPreview2Network>('wasi:sockets/network@0.2.0.network');

  late final ComponentResourceType<_WASIPreview2ResolveAddressStream>
  _resolveAddressStreamType = table
      .defineType<_WASIPreview2ResolveAddressStream>(
        'wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream',
      );

  late final ComponentResourceType<_WASIPreview2TcpSocket> _tcpSocketType =
      table.defineType<_WASIPreview2TcpSocket>(
        'wasi:sockets/tcp@0.2.0.tcp-socket',
        onDrop: _dropTcpSocket,
      );

  late final ComponentResourceType<_WASIPreview2UdpSocket> _udpSocketType =
      table.defineType<_WASIPreview2UdpSocket>(
        'wasi:sockets/udp@0.2.0.udp-socket',
        onDrop: _dropUdpSocket,
      );

  late final ComponentResourceType<_WASIPreview2IncomingDatagramStream>
  _incomingDatagramStreamType = table
      .defineType<_WASIPreview2IncomingDatagramStream>(
        'wasi:sockets/udp@0.2.0.incoming-datagram-stream',
        onDrop: (stream) => stream.generation.release(),
      );

  late final ComponentResourceType<_WASIPreview2OutgoingDatagramStream>
  _outgoingDatagramStreamType = table
      .defineType<_WASIPreview2OutgoingDatagramStream>(
        'wasi:sockets/udp@0.2.0.outgoing-datagram-stream',
        onDrop: (stream) => stream.generation.release(),
      );

  /// Standard `wasi:sockets@0.2.0` import callbacks.
  late final Map<String, WitAdapterCallback>
  imports = Map<String, WitAdapterCallback>.unmodifiable({
    'wasi:sockets/instance-network@0.2.0.instance-network': (_) =>
        _instanceNetwork(),
    'wasi:sockets/ip-name-lookup@0.2.0.resolve-addresses': (args) =>
        _resolve(wit.handle(args[0]), args[1] as String),
    'wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.resolve-next-address':
        (args) => _resolveNextAddress(wit.handle(args[0])),
    'wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream.subscribe':
        (args) => _subscribeResolveStream(wit.handle(args[0])),
    'wasi:sockets/tcp-create-socket@0.2.0.create-tcp-socket': (args) =>
        _createTcpSocket(args[0]),
    'wasi:sockets/tcp@0.2.0.tcp-socket.start-bind': (args) =>
        _tcpStartBind(wit.handle(args[0]), wit.handle(args[1]), args[2]),
    'wasi:sockets/tcp@0.2.0.tcp-socket.finish-bind': (args) =>
        _tcpFinishBind(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.start-connect': (args) =>
        _tcpStartConnect(wit.handle(args[0]), wit.handle(args[1]), args[2]),
    'wasi:sockets/tcp@0.2.0.tcp-socket.finish-connect': (args) =>
        _tcpFinishConnect(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.start-listen': (args) =>
        _tcpStartListen(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.finish-listen': (args) =>
        _tcpFinishListen(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.accept': (args) =>
        _tcpAccept(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.local-address': (args) =>
        _tcpLocalAddress(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.remote-address': (args) =>
        _tcpRemoteAddress(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.is-listening': (args) =>
        _tcpIsListening(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.address-family': (args) =>
        _tcpAddressFamily(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-listen-backlog-size': (args) =>
        _tcpSetPositiveU64(wit.handle(args[0]), wit.u64(args[1])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.keep-alive-enabled': (args) =>
        _tcpBoolOption(wit.handle(args[0]), (socket) => socket.keepAlive),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-keep-alive-enabled': (args) =>
        _tcpSetBoolOption(
          wit.handle(args[0]),
          args[1] as bool,
          (socket, value) => socket.keepAlive = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.keep-alive-idle-time': (args) =>
        _tcpU64Option(wit.handle(args[0]), (socket) => socket.keepAliveIdle),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-keep-alive-idle-time': (args) =>
        _tcpSetU64Option(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.keepAliveIdle = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.keep-alive-interval': (args) =>
        _tcpU64Option(
          wit.handle(args[0]),
          (socket) => socket.keepAliveInterval,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-keep-alive-interval': (args) =>
        _tcpSetU64Option(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.keepAliveInterval = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.keep-alive-count': (args) =>
        _tcpU32Option(wit.handle(args[0]), (socket) => socket.keepAliveCount),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-keep-alive-count': (args) =>
        _tcpSetU32Option(
          wit.handle(args[0]),
          wit.u32(args[1]),
          (socket, value) => socket.keepAliveCount = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.hop-limit': (args) =>
        _tcpU8Option(wit.handle(args[0]), (socket) => socket.hopLimit),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-hop-limit': (args) =>
        _tcpSetU8Option(
          wit.handle(args[0]),
          wit.u8(args[1]),
          (socket, value) => socket.hopLimit = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.receive-buffer-size': (args) =>
        _tcpU64Option(wit.handle(args[0]), (socket) => socket.receiveBuffer),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-receive-buffer-size': (args) =>
        _tcpSetU64Option(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.receiveBuffer = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.send-buffer-size': (args) =>
        _tcpU64Option(wit.handle(args[0]), (socket) => socket.sendBuffer),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-send-buffer-size': (args) =>
        _tcpSetU64Option(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.sendBuffer = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.subscribe': (args) =>
        _tcpSubscribe(wit.handle(args[0])),
    'wasi:sockets/tcp@0.2.0.tcp-socket.shutdown': (args) =>
        _tcpShutdown(wit.handle(args[0]), args[1]),
    'wasi:sockets/udp-create-socket@0.2.0.create-udp-socket': (args) =>
        _createUdpSocket(args[0]),
    'wasi:sockets/udp@0.2.0.udp-socket.start-bind': (args) =>
        _udpStartBind(wit.handle(args[0]), wit.handle(args[1]), args[2]),
    'wasi:sockets/udp@0.2.0.udp-socket.finish-bind': (args) =>
        _udpFinishBind(wit.handle(args[0])),
    'wasi:sockets/udp@0.2.0.udp-socket.stream': (args) =>
        _udpStream(wit.handle(args[0]), args[1]),
    'wasi:sockets/udp@0.2.0.udp-socket.local-address': (args) =>
        _udpLocalAddress(wit.handle(args[0])),
    'wasi:sockets/udp@0.2.0.udp-socket.remote-address': (args) =>
        _udpRemoteAddress(wit.handle(args[0])),
    'wasi:sockets/udp@0.2.0.udp-socket.address-family': (args) =>
        _udpAddressFamily(wit.handle(args[0])),
    'wasi:sockets/udp@0.2.0.udp-socket.unicast-hop-limit': (args) =>
        _udpU8Option(wit.handle(args[0]), (socket) => socket.hopLimit),
    'wasi:sockets/udp@0.2.0.udp-socket.set-unicast-hop-limit': (args) =>
        _udpSetU8Option(
          wit.handle(args[0]),
          wit.u8(args[1]),
          (socket, value) => socket.hopLimit = value,
        ),
    'wasi:sockets/udp@0.2.0.udp-socket.receive-buffer-size': (args) =>
        _udpU64Option(wit.handle(args[0]), (socket) => socket.receiveBuffer),
    'wasi:sockets/udp@0.2.0.udp-socket.set-receive-buffer-size': (args) =>
        _udpSetU64Option(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.receiveBuffer = value,
        ),
    'wasi:sockets/udp@0.2.0.udp-socket.send-buffer-size': (args) =>
        _udpU64Option(wit.handle(args[0]), (socket) => socket.sendBuffer),
    'wasi:sockets/udp@0.2.0.udp-socket.set-send-buffer-size': (args) =>
        _udpSetU64Option(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.sendBuffer = value,
        ),
    'wasi:sockets/udp@0.2.0.udp-socket.subscribe': (args) =>
        _udpSubscribe(wit.handle(args[0])),
    'wasi:sockets/udp@0.2.0.incoming-datagram-stream.receive': (args) =>
        _receiveDatagrams(wit.handle(args[0]), wit.u64(args[1])),
    'wasi:sockets/udp@0.2.0.incoming-datagram-stream.subscribe': (args) =>
        _incomingDatagramSubscribe(wit.handle(args[0])),
    'wasi:sockets/udp@0.2.0.outgoing-datagram-stream.check-send': (args) =>
        _checkDatagramSend(wit.handle(args[0])),
    'wasi:sockets/udp@0.2.0.outgoing-datagram-stream.send': (args) =>
        _sendDatagrams(wit.handle(args[0]), args[1]),
    'wasi:sockets/udp@0.2.0.outgoing-datagram-stream.subscribe': (args) =>
        _outgoingDatagramSubscribe(wit.handle(args[0])),
  });

  int _instanceNetwork() {
    return table.insert<_WASIPreview2Network>(
      _networkType,
      const _WASIPreview2Network(0),
    );
  }

  ComponentValueData _resolve(int networkHandle, String name) {
    if (_network(networkHandle) == null) {
      return _errorResult('invalid-argument');
    }
    final literal = WASIIpAddress.parse(name);
    final resolverName = literal == null ? asciiDomainName(name) : null;
    if (literal == null && resolverName == null) {
      return _errorResult('invalid-argument');
    }
    _WASIPreview2ResolveAddressStream stream;
    try {
      stream = _WASIPreview2ResolveAddressStream(
        literal == null
            ? _resolveAddresses(resolverName!)
            : <WASIIpAddress>[literal],
      );
    } on Object catch (error) {
      stream = _WASIPreview2ResolveAddressStream.failed(
        _addressResolverErrorCode(error),
      );
    }
    final handle = table.insert<_WASIPreview2ResolveAddressStream>(
      _resolveAddressStreamType,
      stream,
    );
    return wit.ok(wit.integerData(handle));
  }

  ComponentValueData _resolveNextAddress(int handle) {
    final stream = _resolveAddressStream(handle);
    if (stream == null) {
      return _errorResult('invalid-argument');
    }
    final result = stream.next();
    if (!result.isOk) {
      return _errorResult(result.errorCode!);
    }
    final address = result.value;
    return wit.ok(address == null ? wit.none() : wit.some(address.toWit()));
  }

  int _subscribeResolveStream(int handle) {
    final stream = _requireResolveAddressStream(handle);
    final pollable = pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => stream.isReady,
        waitReady: stream.waitReady,
      ),
    );
    table.attachChild(handle, pollable);
    return pollable;
  }

  ComponentValueData _createTcpSocket(Object? familyValue) {
    final family = socketFamily(familyValue);
    if (family == null) {
      return _errorResult('invalid-argument');
    }
    final handle = table.insert<_WASIPreview2TcpSocket>(
      _tcpSocketType,
      _WASIPreview2TcpSocket(family),
    );
    return wit.ok(wit.integerData(handle));
  }

  ComponentValueData _createUdpSocket(Object? familyValue) {
    final family = socketFamily(familyValue);
    if (family == null) {
      return _errorResult('invalid-argument');
    }
    final handle = table.insert<_WASIPreview2UdpSocket>(
      _udpSocketType,
      _WASIPreview2UdpSocket(family),
    );
    return wit.ok(wit.integerData(handle));
  }

  ComponentValueData _tcpStartBind(
    int handle,
    int networkHandle,
    Object? addressValue,
  ) {
    final socket = _tcpSocket(handle);
    final network = _network(networkHandle);
    if (socket == null || network == null) {
      return _errorResult('invalid-argument');
    }
    final address = socketAddress(addressValue);
    if (address == null || address.family != socket.family) {
      return _errorResult('invalid-argument');
    }
    if (socket.state != _TcpSocketState.unbound) {
      return _errorResult('invalid-state');
    }
    final operation = _backend.startTcpBind(address);
    final immediate = operation.resultOrNull;
    if (immediate != null && !immediate.isOk) {
      operation.dispose();
      return _errorResult(immediate.errorCode!);
    }
    socket.pendingBind = operation;
    socket.pendingNetworkId = network.id;
    socket.state = _TcpSocketState.binding;
    return wit.ok();
  }

  ComponentValueData _tcpFinishBind(int handle) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final operation = socket.pendingBind;
    if (operation == null) {
      return _errorResult('not-in-progress');
    }
    final result = operation.resultOrNull;
    if (result == null) {
      return _errorResult('would-block');
    }
    socket.pendingBind = null;
    if (!result.isOk) {
      socket.pendingNetworkId = null;
      socket.state = _TcpSocketState.unbound;
      return _errorResult(result.errorCode!);
    }
    socket.localAddress = result.value!;
    socket.networkId = socket.pendingNetworkId;
    socket.pendingNetworkId = null;
    socket.state = _TcpSocketState.bound;
    return wit.ok();
  }

  ComponentValueData _tcpStartConnect(
    int handle,
    int networkHandle,
    Object? addressValue,
  ) {
    final socket = _tcpSocket(handle);
    final network = _network(networkHandle);
    if (socket == null || network == null) {
      return _errorResult('invalid-argument');
    }
    final address = socketAddress(addressValue);
    if (address == null ||
        address.family != socket.family ||
        !_isValidTcpRemoteAddress(address)) {
      return _errorResult('invalid-argument');
    }
    if (socket.state != _TcpSocketState.unbound &&
        socket.state != _TcpSocketState.bound) {
      return _errorResult('invalid-state');
    }
    if (socket.networkId case final networkId? when networkId != network.id) {
      return _errorResult('invalid-argument');
    }
    socket.pendingConnect = _backend.startTcpConnect(
      localAddress: socket.localAddress,
      remoteAddress: address,
    );
    socket.pendingNetworkId = network.id;
    socket.state = _TcpSocketState.connecting;
    return wit.ok();
  }

  ComponentValueData _tcpFinishConnect(int handle) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final operation = socket.pendingConnect;
    if (operation == null) {
      return _errorResult('not-in-progress');
    }
    final result = operation.resultOrNull;
    if (result == null) {
      return _errorResult('would-block');
    }
    socket.pendingConnect = null;
    if (!result.isOk) {
      socket.pendingNetworkId = null;
      socket.state = _TcpSocketState.closed;
      return _errorResult(result.errorCode!);
    }
    final connection = result.value!;
    final input = streamsHost.insertInputStream(connection.inputStream);
    final output = streamsHost.insertOutputStream(connection.outputStream);
    table.attachChild(handle, input);
    table.attachChild(handle, output);
    socket.connection = connection;
    socket.localAddress = connection.localAddress;
    socket.remoteAddress = connection.remoteAddress;
    socket.networkId = socket.pendingNetworkId;
    socket.pendingNetworkId = null;
    socket.state = _TcpSocketState.connected;
    return wit.ok(wit.tuple([wit.integerData(input), wit.integerData(output)]));
  }

  ComponentValueData _tcpStartListen(int handle) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (socket.state != _TcpSocketState.bound) {
      return _errorResult('invalid-state');
    }
    final localAddress = socket.localAddress;
    if (localAddress == null) {
      return _errorResult('invalid-state');
    }
    socket.pendingListen = _backend.startTcpListen(
      localAddress: localAddress,
      backlog: socket.listenBacklog,
    );
    socket.state = _TcpSocketState.listeningStarting;
    return wit.ok();
  }

  ComponentValueData _tcpFinishListen(int handle) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final operation = socket.pendingListen;
    if (operation == null) {
      return _errorResult('not-in-progress');
    }
    final result = operation.resultOrNull;
    if (result == null) {
      return _errorResult('would-block');
    }
    socket.pendingListen = null;
    if (!result.isOk) {
      socket.state = _TcpSocketState.closed;
      return _errorResult(result.errorCode!);
    }
    socket.listener = result.value!;
    socket.localAddress = result.value!.localAddress;
    socket.state = _TcpSocketState.listening;
    return wit.ok();
  }

  ComponentValueData _tcpAccept(int handle) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (socket.state != _TcpSocketState.listening || socket.listener == null) {
      return _errorResult('invalid-state');
    }
    final result = socket.listener!.accept();
    if (!result.isOk) {
      return _errorResult(result.errorCode!);
    }
    final connection = result.value!;
    final acceptedSocket = table.insert<_WASIPreview2TcpSocket>(
      _tcpSocketType,
      _WASIPreview2TcpSocket.connected(socket.family, connection),
    );
    final input = streamsHost.insertInputStream(connection.inputStream);
    final output = streamsHost.insertOutputStream(connection.outputStream);
    table.attachChild(acceptedSocket, input);
    table.attachChild(acceptedSocket, output);
    return wit.ok(
      wit.tuple([
        wit.integerData(acceptedSocket),
        wit.integerData(input),
        wit.integerData(output),
      ]),
    );
  }

  ComponentValueData _tcpLocalAddress(int handle) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final address = socket.localAddress;
    return address == null
        ? _errorResult('invalid-state')
        : wit.ok(address.toWit());
  }

  ComponentValueData _tcpRemoteAddress(int handle) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final address = socket.remoteAddress;
    return address == null
        ? _errorResult('invalid-state')
        : wit.ok(address.toWit());
  }

  ComponentValueData _tcpShutdown(int handle, Object? shutdownType) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (socket.state != _TcpSocketState.connected) {
      return _errorResult('invalid-state');
    }
    final type = _caseLabelFromData(shutdownType);
    if (type != 'receive' && type != 'send' && type != 'both') {
      return _errorResult('invalid-argument');
    }
    final connection = socket.connection;
    if (connection == null) {
      return _errorResult('invalid-state');
    }
    final shutdown = connection.shutdown;
    if (shutdown != null) {
      final error = shutdown(type);
      return error == null ? wit.ok() : _errorResult(error);
    }
    if (type != 'both') {
      return _errorResult('not-supported');
    }
    connection.close?.call(type);
    connection.inputStream.close();
    connection.outputStream.close();
    return wit.ok();
  }

  ComponentValueData _udpStartBind(
    int handle,
    int networkHandle,
    Object? addressValue,
  ) {
    final socket = _udpSocket(handle);
    final network = _network(networkHandle);
    if (socket == null || network == null) {
      return _errorResult('invalid-argument');
    }
    final address = socketAddress(addressValue);
    if (address == null || address.family != socket.family) {
      return _errorResult('invalid-argument');
    }
    if (socket.bound || socket.pendingBind != null) {
      return _errorResult('invalid-state');
    }
    socket.pendingBind = _backend.startUdpBind(address);
    socket.pendingNetworkId = network.id;
    return wit.ok();
  }

  ComponentValueData _udpFinishBind(int handle) {
    final socket = _udpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final operation = socket.pendingBind;
    if (operation == null) {
      return _errorResult('not-in-progress');
    }
    final result = operation.resultOrNull;
    if (result == null) {
      return _errorResult('would-block');
    }
    socket.pendingBind = null;
    if (!result.isOk) {
      socket.pendingNetworkId = null;
      return _errorResult(result.errorCode!);
    }
    socket.binding = result.value!;
    socket.bound = true;
    socket.networkId = socket.pendingNetworkId;
    socket.pendingNetworkId = null;
    socket.localAddress = result.value!.localAddress;
    return wit.ok();
  }

  ComponentValueData _udpStream(int handle, Object? remoteAddressValue) {
    final socket = _udpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final binding = socket.binding;
    if (!socket.bound || binding == null) {
      return _errorResult('invalid-state');
    }
    final remoteAddressResult = optionalSocketAddress(remoteAddressValue);
    final remoteAddress = remoteAddressResult.address;
    if (!remoteAddressResult.valid ||
        (remoteAddress != null &&
            (remoteAddress.family != socket.family ||
                !_isValidUdpRemoteAddress(remoteAddress)))) {
      return _errorResult('invalid-argument');
    }
    socket.remoteAddress = remoteAddress;
    socket.streamGeneration?.invalidate();
    final generation = _WASIPreview2UdpStreamGeneration();
    socket.streamGeneration = generation;
    final incoming = table.insert<_WASIPreview2IncomingDatagramStream>(
      _incomingDatagramStreamType,
      _WASIPreview2IncomingDatagramStream(binding, remoteAddress, generation),
    );
    final outgoing = table.insert<_WASIPreview2OutgoingDatagramStream>(
      _outgoingDatagramStreamType,
      _WASIPreview2OutgoingDatagramStream(binding, remoteAddress, generation),
    );
    table.attachChild(handle, incoming);
    table.attachChild(handle, outgoing);
    return wit.ok(
      wit.tuple([wit.integerData(incoming), wit.integerData(outgoing)]),
    );
  }

  ComponentValueData _udpLocalAddress(int handle) {
    final socket = _udpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final address = socket.localAddress;
    return address == null
        ? _errorResult('invalid-state')
        : wit.ok(address.toWit());
  }

  ComponentValueData _udpRemoteAddress(int handle) {
    final socket = _udpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    final address = socket.remoteAddress;
    return address == null
        ? _errorResult('invalid-state')
        : wit.ok(address.toWit());
  }

  ComponentValueData _receiveDatagrams(int handle, BigInt maxResults) {
    final stream = _incomingDatagramStream(handle);
    if (stream == null) {
      return _errorResult('invalid-argument');
    }
    if (!stream.generation.isActive) {
      return _errorResult('invalid-state');
    }
    final result = stream.binding.receive(maxResults);
    if (!result.isOk) {
      return _errorResult(result.errorCode!);
    }
    final remoteFilter = stream.remoteAddress;
    final datagrams = remoteFilter == null
        ? result.value!
        : result.value!
              .where((datagram) => datagram.remoteAddress == remoteFilter)
              .toList(growable: false);
    return wit.ok(
      wit.list([
        for (final datagram in datagrams)
          wit.record([
            wit.u8ListData(datagram.data),
            datagram.remoteAddress.toWit(),
          ]),
      ]),
    );
  }

  ComponentValueData _checkDatagramSend(int handle) {
    final stream = _outgoingDatagramStream(handle);
    if (stream == null) {
      return _errorResult('invalid-argument');
    }
    if (!stream.generation.isActive) {
      return _errorResult('invalid-state');
    }
    final permit = stream.binding.canSend
        ? stream.binding.sendCapacity
        : BigInt.zero;
    stream.sendPermit = permit;
    return wit.ok(wit.integerData(permit));
  }

  ComponentValueData _sendDatagrams(int handle, Object? value) {
    final stream = _outgoingDatagramStream(handle);
    if (stream == null) {
      return _errorResult('invalid-argument');
    }
    if (!stream.generation.isActive) {
      return _errorResult('invalid-state');
    }
    final permit = stream.sendPermit;
    if (permit == null) {
      throw StateError('send requires a preceding check-send');
    }
    stream.sendPermit = null;
    if (value is ComponentValueData &&
        value.kind == ComponentValueDataKind.list &&
        BigInt.from(value.items.length) > permit) {
      throw StateError('send exceeds the preceding check-send permit');
    }
    final datagrams = _outgoingDatagramsFromData(
      value,
      stream.remoteAddress,
      stream.binding.localAddress.family,
    );
    if (datagrams == null) {
      return _errorResult('invalid-argument');
    }
    var sent = 0;
    for (final datagram in datagrams) {
      final result = stream.binding.send(datagram);
      if (result.isOk) {
        sent++;
      } else if (sent > 0 || result.errorCode == 'would-block') {
        break;
      } else {
        return _errorResult(result.errorCode!);
      }
    }
    return wit.ok(wit.integerData(BigInt.from(sent)));
  }

  bool _tcpIsListening(int handle) {
    return _requireTcpSocket(handle).state == _TcpSocketState.listening;
  }

  ComponentValueData _tcpAddressFamily(int handle) {
    return socketFamilyData(_requireTcpSocket(handle).family);
  }

  int _tcpSubscribe(int handle) {
    final socket = _requireTcpSocket(handle);
    final pollable = pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => _tcpSocketReady(socket),
        waitReady: () => _waitTcpSocketReady(socket),
      ),
    );
    table.attachChild(handle, pollable);
    return pollable;
  }

  ComponentValueData _udpAddressFamily(int handle) {
    return socketFamilyData(_requireUdpSocket(handle).family);
  }

  int _udpSubscribe(int handle) {
    final socket = _requireUdpSocket(handle);
    final pollable = pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => _udpSocketReady(socket),
        waitReady: () => _waitUdpSocketReady(socket),
      ),
    );
    table.attachChild(handle, pollable);
    return pollable;
  }

  int _incomingDatagramSubscribe(int handle) {
    final stream = _requireIncomingDatagramStream(handle);
    final pollable = pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => !stream.generation.isActive || stream.binding.canReceive,
        waitReady: () => stream.generation.isActive
            ? Future.any<void>([
                stream.binding.waitReceive(),
                stream.generation.waitInactive(),
              ])
            : Future<void>.value(),
      ),
    );
    table.attachChild(handle, pollable);
    return pollable;
  }

  int _outgoingDatagramSubscribe(int handle) {
    final stream = _requireOutgoingDatagramStream(handle);
    final pollable = pollHost.insert(
      WASIPreview2Pollable(
        isReady: () => !stream.generation.isActive || stream.binding.canSend,
        waitReady: () => stream.generation.isActive
            ? Future.any<void>([
                stream.binding.waitSend(),
                stream.generation.waitInactive(),
              ])
            : Future<void>.value(),
      ),
    );
    table.attachChild(handle, pollable);
    return pollable;
  }

  bool _tcpSocketReady(_WASIPreview2TcpSocket socket) {
    return switch (socket.state) {
      _TcpSocketState.binding => socket.pendingBind?.isReady ?? true,
      _TcpSocketState.connecting => socket.pendingConnect?.isReady ?? true,
      _TcpSocketState.listeningStarting =>
        socket.pendingListen?.isReady ?? true,
      _TcpSocketState.listening => socket.listener?.canAccept ?? true,
      _ => true,
    };
  }

  Future<void> _waitTcpSocketReady(_WASIPreview2TcpSocket socket) {
    return switch (socket.state) {
      _TcpSocketState.binding =>
        socket.pendingBind?.waitReady() ?? Future<void>.value(),
      _TcpSocketState.connecting =>
        socket.pendingConnect?.waitReady() ?? Future<void>.value(),
      _TcpSocketState.listeningStarting =>
        socket.pendingListen?.waitReady() ?? Future<void>.value(),
      _TcpSocketState.listening =>
        socket.listener?.waitAccept() ?? Future<void>.value(),
      _ => Future<void>.value(),
    };
  }

  bool _udpSocketReady(_WASIPreview2UdpSocket socket) {
    final operation = socket.pendingBind;
    if (operation != null) {
      return operation.isReady;
    }
    final binding = socket.binding;
    return binding == null || binding.canReceive || binding.canSend;
  }

  Future<void> _waitUdpSocketReady(_WASIPreview2UdpSocket socket) {
    final operation = socket.pendingBind;
    if (operation != null) {
      return operation.waitReady();
    }
    final binding = socket.binding;
    if (binding == null) {
      return Future<void>.value();
    }
    return Future.any<void>(<Future<void>>[
      binding.waitReceive(),
      binding.waitSend(),
    ]);
  }

  bool get _supportsTcpSocketOptions {
    final backend = _backend;
    return backend is! WASIPreview2SocketOptionsBackend ||
        (backend as WASIPreview2SocketOptionsBackend).supportsTcpSocketOptions;
  }

  bool get _supportsUdpSocketOptions {
    final backend = _backend;
    return backend is! WASIPreview2SocketOptionsBackend ||
        (backend as WASIPreview2SocketOptionsBackend).supportsUdpSocketOptions;
  }

  ComponentValueData _tcpBoolOption(
    int handle,
    bool Function(_WASIPreview2TcpSocket socket) read,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsTcpSocketOptions) {
      return _errorResult('not-supported');
    }
    return wit.ok(wit.booleanData(read(socket)));
  }

  ComponentValueData _tcpSetBoolOption(
    int handle,
    bool value,
    void Function(_WASIPreview2TcpSocket socket, bool value) write,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsTcpSocketOptions) {
      return _errorResult('not-supported');
    }
    write(socket, value);
    return wit.ok();
  }

  ComponentValueData _tcpU8Option(
    int handle,
    int Function(_WASIPreview2TcpSocket socket) read,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsTcpSocketOptions) {
      return _errorResult('not-supported');
    }
    return wit.ok(wit.integerData(read(socket)));
  }

  ComponentValueData _tcpSetU8Option(
    int handle,
    int value,
    void Function(_WASIPreview2TcpSocket socket, int value) write,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsTcpSocketOptions) {
      return _errorResult('not-supported');
    }
    if (value == 0) {
      return _errorResult('invalid-argument');
    }
    write(socket, value);
    return wit.ok();
  }

  ComponentValueData _tcpU32Option(
    int handle,
    int Function(_WASIPreview2TcpSocket socket) read,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsTcpSocketOptions) {
      return _errorResult('not-supported');
    }
    return wit.ok(wit.integerData(read(socket)));
  }

  ComponentValueData _tcpSetU32Option(
    int handle,
    int value,
    void Function(_WASIPreview2TcpSocket socket, int value) write,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsTcpSocketOptions) {
      return _errorResult('not-supported');
    }
    if (value == 0) {
      return _errorResult('invalid-argument');
    }
    write(socket, value);
    return wit.ok();
  }

  ComponentValueData _tcpU64Option(
    int handle,
    BigInt Function(_WASIPreview2TcpSocket socket) read,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsTcpSocketOptions) {
      return _errorResult('not-supported');
    }
    return wit.ok(wit.integerData(read(socket)));
  }

  ComponentValueData _tcpSetU64Option(
    int handle,
    BigInt value,
    void Function(_WASIPreview2TcpSocket socket, BigInt value) write,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsTcpSocketOptions) {
      return _errorResult('not-supported');
    }
    if (value <= BigInt.zero) {
      return _errorResult('invalid-argument');
    }
    write(socket, value);
    return wit.ok();
  }

  ComponentValueData _tcpSetPositiveU64(int handle, BigInt value) {
    return _tcpSetU64Option(
      handle,
      value,
      (socket, next) => socket.listenBacklog = next,
    );
  }

  ComponentValueData _udpU8Option(
    int handle,
    int Function(_WASIPreview2UdpSocket socket) read,
  ) {
    final socket = _udpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsUdpSocketOptions) {
      return _errorResult('not-supported');
    }
    return wit.ok(wit.integerData(read(socket)));
  }

  ComponentValueData _udpSetU8Option(
    int handle,
    int value,
    void Function(_WASIPreview2UdpSocket socket, int value) write,
  ) {
    final socket = _udpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsUdpSocketOptions) {
      return _errorResult('not-supported');
    }
    if (value == 0) {
      return _errorResult('invalid-argument');
    }
    write(socket, value);
    return wit.ok();
  }

  ComponentValueData _udpU64Option(
    int handle,
    BigInt Function(_WASIPreview2UdpSocket socket) read,
  ) {
    final socket = _udpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsUdpSocketOptions) {
      return _errorResult('not-supported');
    }
    return wit.ok(wit.integerData(read(socket)));
  }

  ComponentValueData _udpSetU64Option(
    int handle,
    BigInt value,
    void Function(_WASIPreview2UdpSocket socket, BigInt value) write,
  ) {
    final socket = _udpSocket(handle);
    if (socket == null) {
      return _errorResult('invalid-argument');
    }
    if (!_supportsUdpSocketOptions) {
      return _errorResult('not-supported');
    }
    if (value <= BigInt.zero) {
      return _errorResult('invalid-argument');
    }
    write(socket, value);
    return wit.ok();
  }

  void _dropTcpSocket(_WASIPreview2TcpSocket socket) {
    socket.pendingBind?.dispose();
    socket.pendingConnect?.dispose(disposeValue: _disposeTcpConnection);
    socket.pendingListen?.dispose(disposeValue: (listener) => listener.close());
    socket.listener?.close();
    final connection = socket.connection;
    if (connection != null) {
      _disposeTcpConnection(connection);
    }
    socket.state = _TcpSocketState.closed;
  }

  void _dropUdpSocket(_WASIPreview2UdpSocket socket) {
    socket.pendingBind?.dispose(disposeValue: (binding) => binding.close());
    socket.streamGeneration?.invalidate();
    socket.binding?.close();
  }

  void _disposeTcpConnection(WASIPreview2TcpConnection connection) {
    final dispose = connection.dispose;
    if (dispose != null) {
      dispose();
    } else {
      connection.close?.call('both');
      connection.inputStream.close();
      connection.outputStream.close();
    }
  }

  _WASIPreview2Network? _network(int handle) {
    try {
      return table.get<_WASIPreview2Network>(_networkType, handle);
    } on StateError {
      return null;
    }
  }

  _WASIPreview2ResolveAddressStream? _resolveAddressStream(int handle) {
    try {
      return table.get<_WASIPreview2ResolveAddressStream>(
        _resolveAddressStreamType,
        handle,
      );
    } on StateError {
      return null;
    }
  }

  _WASIPreview2ResolveAddressStream _requireResolveAddressStream(int handle) {
    return table.get<_WASIPreview2ResolveAddressStream>(
      _resolveAddressStreamType,
      handle,
    );
  }

  _WASIPreview2TcpSocket? _tcpSocket(int handle) {
    try {
      return table.get<_WASIPreview2TcpSocket>(_tcpSocketType, handle);
    } on StateError {
      return null;
    }
  }

  _WASIPreview2TcpSocket _requireTcpSocket(int handle) {
    return table.get<_WASIPreview2TcpSocket>(_tcpSocketType, handle);
  }

  _WASIPreview2UdpSocket? _udpSocket(int handle) {
    try {
      return table.get<_WASIPreview2UdpSocket>(_udpSocketType, handle);
    } on StateError {
      return null;
    }
  }

  _WASIPreview2UdpSocket _requireUdpSocket(int handle) {
    return table.get<_WASIPreview2UdpSocket>(_udpSocketType, handle);
  }

  _WASIPreview2IncomingDatagramStream? _incomingDatagramStream(int handle) {
    try {
      return table.get<_WASIPreview2IncomingDatagramStream>(
        _incomingDatagramStreamType,
        handle,
      );
    } on StateError {
      return null;
    }
  }

  _WASIPreview2IncomingDatagramStream _requireIncomingDatagramStream(
    int handle,
  ) {
    return table.get<_WASIPreview2IncomingDatagramStream>(
      _incomingDatagramStreamType,
      handle,
    );
  }

  _WASIPreview2OutgoingDatagramStream? _outgoingDatagramStream(int handle) {
    try {
      return table.get<_WASIPreview2OutgoingDatagramStream>(
        _outgoingDatagramStreamType,
        handle,
      );
    } on StateError {
      return null;
    }
  }

  _WASIPreview2OutgoingDatagramStream _requireOutgoingDatagramStream(
    int handle,
  ) {
    return table.get<_WASIPreview2OutgoingDatagramStream>(
      _outgoingDatagramStreamType,
      handle,
    );
  }
}

final class _ResolvedSocketsHostParts {
  const _ResolvedSocketsHostParts({
    required this.table,
    required this.pollHost,
    required this.streamsHost,
  });

  final ComponentResourceTable table;
  final WASIPreview2PollHost pollHost;
  final WASIPreview2StreamsHost streamsHost;
}

_ResolvedSocketsHostParts _resolveSocketsHostParts(
  ComponentResourceTable? table,
  WASIPreview2PollHost? pollHost,
  WASIPreview2StreamsHost? streamsHost,
) {
  final resolvedTable =
      table ??
      pollHost?.table ??
      streamsHost?.table ??
      ComponentResourceTable();
  if (pollHost != null && !identical(resolvedTable, pollHost.table)) {
    throw ArgumentError.value(
      pollHost,
      'pollHost',
      'must use the same component resource table as sockets',
    );
  }
  if (streamsHost != null && !identical(resolvedTable, streamsHost.table)) {
    throw ArgumentError.value(
      streamsHost,
      'streamsHost',
      'must use the same component resource table as sockets',
    );
  }
  final resolvedPollHost =
      pollHost ??
      streamsHost?.pollHost ??
      WASIPreview2PollHost(table: resolvedTable);
  if (streamsHost != null &&
      !identical(resolvedPollHost, streamsHost.pollHost)) {
    throw ArgumentError.value(
      streamsHost,
      'streamsHost',
      'must use the same Preview2 poll host as sockets',
    );
  }
  return _ResolvedSocketsHostParts(
    table: resolvedTable,
    pollHost: resolvedPollHost,
    streamsHost:
        streamsHost ??
        WASIPreview2StreamsHost(
          table: resolvedTable,
          pollHost: resolvedPollHost,
        ),
  );
}

final class _WASIPreview2Network {
  const _WASIPreview2Network(this.id);

  final int id;
}

final class _WASIPreview2ResolveAddressStream {
  _WASIPreview2ResolveAddressStream(
    FutureOr<Iterable<WASIIpAddress>> addresses,
  ) {
    if (addresses is Future<Iterable<WASIIpAddress>>) {
      addresses.then(_complete, onError: _fail);
    } else {
      _complete(addresses);
    }
  }

  _WASIPreview2ResolveAddressStream.failed(String errorCode) {
    _errorCode = errorCode;
    _ready.complete();
  }

  final Completer<void> _ready = Completer<void>();
  List<WASIIpAddress> _addresses = const [];
  String? _errorCode;
  int _offset = 0;

  bool get isReady => _ready.isCompleted;

  Future<void> waitReady() => isReady ? Future<void>.value() : _ready.future;

  WASISocketResult<WASIIpAddress?> next() {
    if (!isReady) {
      return const WASISocketResult<WASIIpAddress?>.error('would-block');
    }
    final errorCode = _errorCode;
    if (errorCode != null) {
      return WASISocketResult<WASIIpAddress?>.error(errorCode);
    }
    if (_offset >= _addresses.length) {
      return const WASISocketResult<WASIIpAddress?>.ok(null);
    }
    return WASISocketResult<WASIIpAddress?>.ok(_addresses[_offset++]);
  }

  void _complete(Iterable<WASIIpAddress> addresses) {
    if (isReady) {
      return;
    }
    try {
      _addresses = <WASIIpAddress>[
        for (final address in addresses)
          if (!isIpv4Mapped(address)) address,
      ];
      if (_addresses.isEmpty) {
        _errorCode = 'name-unresolvable';
      }
    } on Object catch (error) {
      _errorCode = _addressResolverErrorCode(error);
    }
    _ready.complete();
  }

  void _fail(Object error, [StackTrace? _]) {
    if (isReady) {
      return;
    }
    _errorCode = _addressResolverErrorCode(error);
    _ready.complete();
  }
}

enum _TcpSocketState {
  unbound,
  binding,
  bound,
  connecting,
  listeningStarting,
  listening,
  connected,
  closed,
}

final class _WASIPreview2TcpSocket {
  _WASIPreview2TcpSocket(this.family);

  _WASIPreview2TcpSocket.connected(
    this.family,
    WASIPreview2TcpConnection connection,
  ) : state = _TcpSocketState.connected,
      connection = connection,
      localAddress = connection.localAddress,
      remoteAddress = connection.remoteAddress;

  final WASIIpAddressFamily family;
  _TcpSocketState state = _TcpSocketState.unbound;
  WASIIpSocketAddress? localAddress;
  WASIIpSocketAddress? remoteAddress;
  WASISocketOperation<WASIIpSocketAddress>? pendingBind;
  WASISocketOperation<WASIPreview2TcpConnection>? pendingConnect;
  WASISocketOperation<WASITcpListener<WASIPreview2TcpConnection>>?
  pendingListen;
  WASITcpListener<WASIPreview2TcpConnection>? listener;
  WASIPreview2TcpConnection? connection;
  int? networkId;
  int? pendingNetworkId;
  BigInt listenBacklog = BigInt.from(128);
  bool keepAlive = false;
  BigInt keepAliveIdle = BigInt.from(7200000000000);
  BigInt keepAliveInterval = BigInt.from(75000000000);
  int keepAliveCount = 9;
  int hopLimit = 64;
  BigInt receiveBuffer = BigInt.from(65536);
  BigInt sendBuffer = BigInt.from(65536);
}

final class _WASIPreview2UdpSocket {
  _WASIPreview2UdpSocket(this.family);

  final WASIIpAddressFamily family;
  bool bound = false;
  WASIIpSocketAddress? localAddress;
  WASIIpSocketAddress? remoteAddress;
  WASISocketOperation<WASIPreview2UdpBinding>? pendingBind;
  WASIPreview2UdpBinding? binding;
  int? networkId;
  int? pendingNetworkId;
  _WASIPreview2UdpStreamGeneration? streamGeneration;
  int hopLimit = 64;
  BigInt receiveBuffer = BigInt.from(65536);
  BigInt sendBuffer = BigInt.from(65536);
}

final class _WASIPreview2IncomingDatagramStream {
  const _WASIPreview2IncomingDatagramStream(
    this.binding,
    this.remoteAddress,
    this.generation,
  );

  final WASIPreview2UdpBinding binding;
  final WASIIpSocketAddress? remoteAddress;
  final _WASIPreview2UdpStreamGeneration generation;
}

final class _WASIPreview2OutgoingDatagramStream {
  _WASIPreview2OutgoingDatagramStream(
    this.binding,
    this.remoteAddress,
    this.generation,
  );

  final WASIPreview2UdpBinding binding;
  final WASIIpSocketAddress? remoteAddress;
  final _WASIPreview2UdpStreamGeneration generation;
  BigInt? sendPermit;
}

final class _WASIPreview2UdpStreamGeneration {
  bool _active = true;
  int _references = 2;
  final Completer<void> _inactive = Completer<void>();

  bool get isActive => _active;

  Future<void> waitInactive() =>
      _active ? _inactive.future : Future<void>.value();

  void invalidate() {
    if (!_active) {
      return;
    }
    _active = false;
    _inactive.complete();
  }

  void release() {
    if (_references == 0) {
      return;
    }
    _references--;
    if (_references == 0) {
      invalidate();
    }
  }
}

String _addressResolverErrorCode(Object error) {
  if (error is WASIAddressResolverError &&
      _resolverErrorCodes.contains(error.errorCode)) {
    return error.errorCode;
  }
  return 'name-unresolvable';
}

const Set<String> _resolverErrorCodes = <String>{
  'name-unresolvable',
  'temporary-resolver-failure',
  'permanent-resolver-failure',
};

List<WASIDatagram>? _outgoingDatagramsFromData(
  Object? value,
  WASIIpSocketAddress? streamRemoteAddress,
  WASIIpAddressFamily family,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.list) {
    return null;
  }
  final datagrams = <WASIDatagram>[];
  for (final item in value.items) {
    if (item.kind != ComponentValueDataKind.record || item.items.length != 2) {
      return null;
    }
    final data = datagramBytes(item.items[0]);
    final remoteResult = optionalSocketAddress(item.items[1]);
    if (data == null || !remoteResult.valid) {
      return null;
    }
    final providedRemoteAddress = remoteResult.address;
    final WASIIpSocketAddress remoteAddress;
    if (streamRemoteAddress == null) {
      if (providedRemoteAddress == null) {
        return null;
      }
      remoteAddress = providedRemoteAddress;
    } else {
      if (providedRemoteAddress != null &&
          providedRemoteAddress != streamRemoteAddress) {
        return null;
      }
      remoteAddress = streamRemoteAddress;
    }
    if (remoteAddress.family != family ||
        !_isValidUdpRemoteAddress(remoteAddress)) {
      return null;
    }
    datagrams.add(WASIDatagram(data: data, remoteAddress: remoteAddress));
  }
  return datagrams;
}

bool _isValidUdpRemoteAddress(WASIIpSocketAddress address) {
  return address.port != 0 && !_isAnyAddress(address.address);
}

bool _isValidTcpRemoteAddress(WASIIpSocketAddress address) {
  if (!_isValidUdpRemoteAddress(address)) {
    return false;
  }
  final parts = address.address.parts;
  if (address.family == WASIIpAddressFamily.ipv4) {
    final multicast = parts[0] >= 224 && parts[0] <= 239;
    final limitedBroadcast = parts.every((part) => part == 0xff);
    return !multicast && !limitedBroadcast;
  }
  final multicast = parts[0] & 0xff00 == 0xff00;
  return !multicast && !isIpv4Mapped(address.address);
}

bool _isAnyAddress(WASIIpAddress address) {
  return address.parts.every((part) => part == 0);
}

String _caseLabelFromData(Object? value) {
  if (value is ComponentValueData &&
      (value.kind == ComponentValueDataKind.enumeration ||
          value.kind == ComponentValueDataKind.variant)) {
    return value.label ?? 'case-${value.index}';
  }
  return 'unknown';
}

ComponentValueData _errorResult(String code) {
  final index = _networkErrorCodeIndexes[code];
  return wit.result(
    false,
    wit.enumData(index == null ? 'unknown' : code, index ?? 0),
  );
}

const Map<String, int> _networkErrorCodeIndexes = <String, int>{
  'unknown': 0,
  'access-denied': 1,
  'not-supported': 2,
  'invalid-argument': 3,
  'out-of-memory': 4,
  'timeout': 5,
  'concurrency-conflict': 6,
  'not-in-progress': 7,
  'would-block': 8,
  'invalid-state': 9,
  'new-socket-limit': 10,
  'address-not-bindable': 11,
  'address-in-use': 12,
  'remote-unreachable': 13,
  'connection-refused': 14,
  'connection-reset': 15,
  'connection-aborted': 16,
  'datagram-too-large': 17,
  'name-unresolvable': 18,
  'temporary-resolver-failure': 19,
  'permanent-resolver-failure': 20,
};

/// Internal canonical ABI access to this host's resource identities.
extension WASIPreview2SocketsResourceTypes on WASIPreview2SocketsHost {
  /// Returns the actual nominal type owned by this host.
  ComponentResourceType<Object>? canonicalResourceType(String resourceName) =>
      switch (resourceName) {
        'network' => _networkType,
        'resolve-address-stream' => _resolveAddressStreamType,
        'tcp-socket' => _tcpSocketType,
        'udp-socket' => _udpSocketType,
        'incoming-datagram-stream' => _incomingDatagramStreamType,
        'outgoing-datagram-stream' => _outgoingDatagramStreamType,
        _ => null,
      };
}
