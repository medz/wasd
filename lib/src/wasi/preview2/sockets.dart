import 'dart:async';

import '../../component/model.dart';
import '../../component/resource_table.dart';
import '../../component/wit_adapter.dart';
import '../../host/sockets.dart';
import '../component/sockets.dart';
import '../component/values.dart' as wit;
import 'io.dart';
import 'poll.dart';

/// WASI 0.2 `wasi:sockets` host imports.
base class WASIPreview2SocketsHost {
  /// Creates a sockets host backed by [table] or [pollHost].
  WASIPreview2SocketsHost({
    ComponentResourceTable? table,
    WASIPreview2PollHost? pollHost,
    WASIPreview2StreamsHost? streamsHost,
    WASIAddressResolver? resolveAddresses,
    WASISocketsBackend? backend,
  }) : this._resolved(
         _resolveSocketsHostParts(table, pollHost, streamsHost),
         resolveAddresses: resolveAddresses,
         backend: backend,
       );

  WASIPreview2SocketsHost._resolved(
    _ResolvedSocketsHostParts parts, {
    WASIAddressResolver? resolveAddresses,
    WASISocketsBackend? backend,
  }) : this._(
         table: parts.table,
         pollHost: parts.pollHost,
         streamsHost: parts.streamsHost,
         resolveAddresses: resolveAddresses ?? localAddresses,
         backend: backend ?? const WASIUnsupportedSocketsBackend(),
       );

  WASIPreview2SocketsHost._({
    required this.table,
    required this.pollHost,
    required this.streamsHost,
    required WASIAddressResolver resolveAddresses,
    required WASISocketsBackend backend,
  }) : _resolveAddresses = resolveAddresses,
       _backend = backend;

  /// Component resource table that owns sockets resources.
  final ComponentResourceTable table;

  /// Poll host used by sockets `subscribe` operations.
  final WASIPreview2PollHost pollHost;

  /// Streams host used by connected TCP streams.
  final WASIPreview2StreamsHost streamsHost;

  final WASIAddressResolver _resolveAddresses;
  final WASISocketsBackend _backend;

  late final ComponentResourceType<_Network> _networkType = table
      .defineType<_Network>('wasi:sockets/network@0.2.0.network');

  late final ComponentResourceType<_ResolveAddressStream>
  _resolveAddressStreamType = table.defineType<_ResolveAddressStream>(
    'wasi:sockets/ip-name-lookup@0.2.0.resolve-address-stream',
  );

  late final ComponentResourceType<_TcpSocket> _tcpSocketType = table
      .defineType<_TcpSocket>(
        'wasi:sockets/tcp@0.2.0.tcp-socket',
        onDrop: _dropTcpSocket,
      );

  late final ComponentResourceType<_UdpSocket> _udpSocketType = table
      .defineType<_UdpSocket>(
        'wasi:sockets/udp@0.2.0.udp-socket',
        onDrop: _dropUdpSocket,
      );

  late final ComponentResourceType<_IncomingDatagramStream>
  _incomingDatagramStreamType = table.defineType<_IncomingDatagramStream>(
    'wasi:sockets/udp@0.2.0.incoming-datagram-stream',
    onDrop: (stream) => stream.generation.release(),
  );

  late final ComponentResourceType<_OutgoingDatagramStream>
  _outgoingDatagramStreamType = table.defineType<_OutgoingDatagramStream>(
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
        _tcpSetNumberOption(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, next) => socket.listenBacklog = next,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.keep-alive-enabled': (args) =>
        _tcpOption(
          wit.handle(args[0]),
          (socket) => wit.ok(wit.booleanData(socket.keepAlive)),
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-keep-alive-enabled': (args) =>
        _tcpOption(wit.handle(args[0]), (socket) {
          socket.keepAlive = args[1] as bool;
          return wit.ok();
        }),
    'wasi:sockets/tcp@0.2.0.tcp-socket.keep-alive-idle-time': (args) =>
        _tcpNumberOption(wit.handle(args[0]), (socket) => socket.keepAliveIdle),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-keep-alive-idle-time': (args) =>
        _tcpSetNumberOption(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.keepAliveIdle = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.keep-alive-interval': (args) =>
        _tcpNumberOption(
          wit.handle(args[0]),
          (socket) => socket.keepAliveInterval,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-keep-alive-interval': (args) =>
        _tcpSetNumberOption(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.keepAliveInterval = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.keep-alive-count': (args) =>
        _tcpNumberOption(
          wit.handle(args[0]),
          (socket) => socket.keepAliveCount,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-keep-alive-count': (args) =>
        _tcpSetNumberOption(
          wit.handle(args[0]),
          wit.u32(args[1]),
          (socket, value) => socket.keepAliveCount = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.hop-limit': (args) =>
        _tcpNumberOption(wit.handle(args[0]), (socket) => socket.hopLimit),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-hop-limit': (args) =>
        _tcpSetNumberOption(
          wit.handle(args[0]),
          wit.u8(args[1]),
          (socket, value) => socket.hopLimit = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.receive-buffer-size': (args) =>
        _tcpNumberOption(wit.handle(args[0]), (socket) => socket.receiveBuffer),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-receive-buffer-size': (args) =>
        _tcpSetNumberOption(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.receiveBuffer = value,
        ),
    'wasi:sockets/tcp@0.2.0.tcp-socket.send-buffer-size': (args) =>
        _tcpNumberOption(wit.handle(args[0]), (socket) => socket.sendBuffer),
    'wasi:sockets/tcp@0.2.0.tcp-socket.set-send-buffer-size': (args) =>
        _tcpSetNumberOption(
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
        _udpNumberOption(wit.handle(args[0]), (socket) => socket.hopLimit),
    'wasi:sockets/udp@0.2.0.udp-socket.set-unicast-hop-limit': (args) =>
        _udpSetNumberOption(
          wit.handle(args[0]),
          wit.u8(args[1]),
          (socket, value) => socket.hopLimit = value,
        ),
    'wasi:sockets/udp@0.2.0.udp-socket.receive-buffer-size': (args) =>
        _udpNumberOption(wit.handle(args[0]), (socket) => socket.receiveBuffer),
    'wasi:sockets/udp@0.2.0.udp-socket.set-receive-buffer-size': (args) =>
        _udpSetNumberOption(
          wit.handle(args[0]),
          wit.u64(args[1]),
          (socket, value) => socket.receiveBuffer = value,
        ),
    'wasi:sockets/udp@0.2.0.udp-socket.send-buffer-size': (args) =>
        _udpNumberOption(wit.handle(args[0]), (socket) => socket.sendBuffer),
    'wasi:sockets/udp@0.2.0.udp-socket.set-send-buffer-size': (args) =>
        _udpSetNumberOption(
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
    return table.insert<_Network>(_networkType, const _Network(0));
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
    _ResolveAddressStream stream;
    try {
      stream = _ResolveAddressStream(
        literal == null
            ? _resolveAddresses(resolverName!)
            : <WASIIpAddress>[literal],
      );
    } on Object catch (error) {
      stream = _ResolveAddressStream.failed(_addressResolverErrorCode(error));
    }
    final handle = table.insert<_ResolveAddressStream>(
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
    final handle = table.insert<_TcpSocket>(_tcpSocketType, _TcpSocket(family));
    return wit.ok(wit.integerData(handle));
  }

  ComponentValueData _createUdpSocket(Object? familyValue) {
    final family = socketFamily(familyValue);
    if (family == null) {
      return _errorResult('invalid-argument');
    }
    final handle = table.insert<_UdpSocket>(_udpSocketType, _UdpSocket(family));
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
    socket.binding = result.value!;
    socket.localAddress = socket.binding!.localAddress;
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
      binding: socket.binding,
    );
    socket.binding = null;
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
    if (result.isOk) table.requireHandleCapacity(2);
    socket.pendingConnect = null;
    if (!result.isOk) {
      socket.pendingNetworkId = null;
      socket.state = _TcpSocketState.closed;
      return _errorResult(result.errorCode!);
    }
    final connection = result.value!;
    final (input, output) = _attachStreams(handle, socket, connection);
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
      binding: socket.binding,
    );
    socket.binding = null;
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
    if (!socket.listener!.canAccept) return _errorResult('would-block');
    table.requireHandleCapacity(3);
    final result = socket.listener!.accept();
    if (!result.isOk) {
      return _errorResult(result.errorCode!);
    }
    final connection = result.value!;
    final accepted = _TcpSocket.connected(socket.family, connection);
    final acceptedSocket = table.insert(_tcpSocketType, accepted);
    final (input, output) = _attachStreams(
      acceptedSocket,
      accepted,
      connection,
    );
    return wit.ok(
      wit.tuple([
        wit.integerData(acceptedSocket),
        wit.integerData(input),
        wit.integerData(output),
      ]),
    );
  }

  (int, int) _attachStreams(
    int parent,
    _TcpSocket socket,
    WASITcpConnection connection,
  ) {
    final streams = socket.streams = TcpStreams(connection);
    final input = streamsHost.insertInputStream(streams.input);
    final output = streamsHost.insertOutputStream(streams.output);
    table.attachChild(parent, input);
    table.attachChild(parent, output);
    streams.start();
    return (input, output);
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
    socket.streams!.shutdown(type);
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
    table.requireHandleCapacity(2);
    socket.remoteAddress = remoteAddress;
    socket.streamGeneration?.invalidate();
    final generation = _UdpStreamGeneration();
    socket.streamGeneration = generation;
    final incoming = table.insert<_IncomingDatagramStream>(
      _incomingDatagramStreamType,
      _IncomingDatagramStream(binding, remoteAddress, generation),
    );
    final outgoing = table.insert<_OutgoingDatagramStream>(
      _outgoingDatagramStreamType,
      _OutgoingDatagramStream(binding, remoteAddress, generation),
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
    final filter = stream.remoteAddress;
    final datagrams = <ComponentValueData>[];
    final limit = maxResults.toInt();
    while (datagrams.length < limit) {
      final result = stream.binding.tryReceive();
      if (!result.isOk) {
        if (datagrams.isEmpty) return _errorResult(result.errorCode!);
        break;
      }
      final datagram = result.value;
      if (datagram == null) break;
      if (filter != null && datagram.remoteAddress != filter) continue;
      datagrams.add(
        wit.record([
          wit.u8ListData(datagram.data),
          datagram.remoteAddress.toWit(),
        ]),
      );
    }
    return wit.ok(wit.list(datagrams));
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
      final result = stream.binding.trySend(datagram);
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

  bool _tcpSocketReady(_TcpSocket socket) {
    return switch (socket.state) {
      _TcpSocketState.binding => socket.pendingBind?.isReady ?? true,
      _TcpSocketState.connecting => socket.pendingConnect?.isReady ?? true,
      _TcpSocketState.listeningStarting =>
        socket.pendingListen?.isReady ?? true,
      _TcpSocketState.listening => socket.listener?.canAccept ?? true,
      _ => true,
    };
  }

  Future<void> _waitTcpSocketReady(_TcpSocket socket) {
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

  bool _udpSocketReady(_UdpSocket socket) {
    final operation = socket.pendingBind;
    if (operation != null) {
      return operation.isReady;
    }
    final binding = socket.binding;
    return binding == null || binding.canReceive || binding.canSend;
  }

  Future<void> _waitUdpSocketReady(_UdpSocket socket) {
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

  ComponentValueData _tcpOption(
    int handle,
    ComponentValueData Function(_TcpSocket) use,
  ) {
    final socket = _tcpSocket(handle);
    if (socket == null) return _errorResult('invalid-argument');
    if (_backend case WASISocketOptionsBackend(
      supportsTcpSocketOptions: false,
    )) {
      return _errorResult('not-supported');
    }
    return use(socket);
  }

  ComponentValueData _udpOption(
    int handle,
    ComponentValueData Function(_UdpSocket) use,
  ) {
    final socket = _udpSocket(handle);
    if (socket == null) return _errorResult('invalid-argument');
    if (_backend case WASISocketOptionsBackend(
      supportsUdpSocketOptions: false,
    )) {
      return _errorResult('not-supported');
    }
    return use(socket);
  }

  ComponentValueData _tcpNumberOption(
    int handle,
    Object Function(_TcpSocket) read,
  ) => _tcpOption(handle, (socket) => wit.ok(wit.integerData(read(socket))));

  ComponentValueData _udpNumberOption(
    int handle,
    Object Function(_UdpSocket) read,
  ) => _udpOption(handle, (socket) => wit.ok(wit.integerData(read(socket))));

  ComponentValueData _tcpSetNumberOption<T extends Object>(
    int handle,
    T value,
    void Function(_TcpSocket, T) write,
  ) => _tcpOption(handle, (socket) {
    if (value == 0 || value == BigInt.zero) {
      return _errorResult('invalid-argument');
    }
    write(socket, value);
    return wit.ok();
  });

  ComponentValueData _udpSetNumberOption<T extends Object>(
    int handle,
    T value,
    void Function(_UdpSocket, T) write,
  ) => _udpOption(handle, (socket) {
    if (value == 0 || value == BigInt.zero) {
      return _errorResult('invalid-argument');
    }
    write(socket, value);
    return wit.ok();
  });

  void _dropTcpSocket(_TcpSocket socket) {
    socket.pendingBind?.dispose(disposeValue: (binding) => binding.close());
    socket.binding?.close();
    socket.pendingConnect?.dispose(
      disposeValue: (connection) => connection.close(),
    );
    socket.pendingListen?.dispose(disposeValue: (listener) => listener.close());
    socket.listener?.close();
    socket.streams?.close();
    socket.state = _TcpSocketState.closed;
  }

  void _dropUdpSocket(_UdpSocket socket) {
    socket.pendingBind?.dispose(disposeValue: (binding) => binding.close());
    socket.streamGeneration?.invalidate();
    socket.binding?.close();
  }

  _Network? _network(int handle) {
    try {
      return table.get<_Network>(_networkType, handle);
    } on StateError {
      return null;
    }
  }

  _ResolveAddressStream? _resolveAddressStream(int handle) {
    try {
      return table.get<_ResolveAddressStream>(
        _resolveAddressStreamType,
        handle,
      );
    } on StateError {
      return null;
    }
  }

  _ResolveAddressStream _requireResolveAddressStream(int handle) {
    return table.get<_ResolveAddressStream>(_resolveAddressStreamType, handle);
  }

  _TcpSocket? _tcpSocket(int handle) {
    try {
      return table.get<_TcpSocket>(_tcpSocketType, handle);
    } on StateError {
      return null;
    }
  }

  _TcpSocket _requireTcpSocket(int handle) {
    return table.get<_TcpSocket>(_tcpSocketType, handle);
  }

  _UdpSocket? _udpSocket(int handle) {
    try {
      return table.get<_UdpSocket>(_udpSocketType, handle);
    } on StateError {
      return null;
    }
  }

  _UdpSocket _requireUdpSocket(int handle) {
    return table.get<_UdpSocket>(_udpSocketType, handle);
  }

  _IncomingDatagramStream? _incomingDatagramStream(int handle) {
    try {
      return table.get<_IncomingDatagramStream>(
        _incomingDatagramStreamType,
        handle,
      );
    } on StateError {
      return null;
    }
  }

  _IncomingDatagramStream _requireIncomingDatagramStream(int handle) {
    return table.get<_IncomingDatagramStream>(
      _incomingDatagramStreamType,
      handle,
    );
  }

  _OutgoingDatagramStream? _outgoingDatagramStream(int handle) {
    try {
      return table.get<_OutgoingDatagramStream>(
        _outgoingDatagramStreamType,
        handle,
      );
    } on StateError {
      return null;
    }
  }

  _OutgoingDatagramStream _requireOutgoingDatagramStream(int handle) {
    return table.get<_OutgoingDatagramStream>(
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

final class _Network {
  const _Network(this.id);

  final int id;
}

final class _ResolveAddressStream {
  _ResolveAddressStream(FutureOr<Iterable<WASIIpAddress>> addresses) {
    if (addresses is Future<Iterable<WASIIpAddress>>) {
      addresses.then(_complete, onError: _fail);
    } else {
      _complete(addresses);
    }
  }

  _ResolveAddressStream.failed(String errorCode) {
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

final class _TcpSocket {
  _TcpSocket(this.family);

  _TcpSocket.connected(this.family, WASITcpConnection connection)
    : state = _TcpSocketState.connected,
      localAddress = connection.localAddress,
      remoteAddress = connection.remoteAddress;

  final WASIIpAddressFamily family;
  _TcpSocketState state = _TcpSocketState.unbound;
  WASIIpSocketAddress? localAddress;
  WASIIpSocketAddress? remoteAddress;
  WASISocketOperation<WASITcpBinding>? pendingBind;
  WASISocketOperation<WASITcpConnection>? pendingConnect;
  WASISocketOperation<WASITcpListener<WASITcpConnection>>? pendingListen;
  WASITcpListener<WASITcpConnection>? listener;
  WASITcpBinding? binding;
  TcpStreams? streams;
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

final class _UdpSocket {
  _UdpSocket(this.family);

  final WASIIpAddressFamily family;
  bool bound = false;
  WASIIpSocketAddress? localAddress;
  WASIIpSocketAddress? remoteAddress;
  WASISocketOperation<WASIUdpBinding>? pendingBind;
  WASIUdpBinding? binding;
  int? networkId;
  int? pendingNetworkId;
  _UdpStreamGeneration? streamGeneration;
  int hopLimit = 64;
  BigInt receiveBuffer = BigInt.from(65536);
  BigInt sendBuffer = BigInt.from(65536);
}

final class _IncomingDatagramStream {
  const _IncomingDatagramStream(
    this.binding,
    this.remoteAddress,
    this.generation,
  );

  final WASIUdpBinding binding;
  final WASIIpSocketAddress? remoteAddress;
  final _UdpStreamGeneration generation;
}

final class _OutgoingDatagramStream {
  _OutgoingDatagramStream(this.binding, this.remoteAddress, this.generation);

  final WASIUdpBinding binding;
  final WASIIpSocketAddress? remoteAddress;
  final _UdpStreamGeneration generation;
  BigInt? sendPermit;
}

final class _UdpStreamGeneration {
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
