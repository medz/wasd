import 'dart:typed_data';

import '../../component/model.dart';
import '../../host/sockets.dart';
import 'values.dart' as wit;

/// Encodes an IP address family.
ComponentValueData socketFamilyData(WASIIpAddressFamily family) =>
    wit.enumData(family.name, family.index);

/// Shared IP representation of the WASI sockets interfaces.
extension IpValue on WASIIpAddress {
  /// Unspecified addresses are valid for local binding only.
  bool get isWildcard => parts.every((part) => part == 0);

  bool get _isUnicast => family == WASIIpAddressFamily.ipv4
      ? parts.first > 0 && parts.first < 224
      : parts.first & 0xff00 != 0xff00 && !isIpv4Mapped(this);

  ComponentValueData get _tuple =>
      wit.tuple([for (final part in parts) wit.integerData(part)]);

  /// Encodes the address variant.
  ComponentValueData toWit() => wit.variant(family.name, family.index, _tuple);
}

/// Shared endpoint representation of the WASI sockets interfaces.
extension SocketValue on WASIIpSocketAddress {
  /// A unicast bind also permits a wildcard address of the same family.
  bool canBindUnicast(WASIIpAddressFamily expected) =>
      family == expected && (address.isWildcard || address._isUnicast);

  /// TCP peers must have a unicast address and a nonzero port.
  bool canConnectTcp(WASIIpAddressFamily expected) =>
      family == expected &&
      port != 0 &&
      address._isUnicast &&
      !address.isWildcard;

  /// Datagram destinations may be multicast but never unspecified.
  bool canSendUdp(WASIIpAddressFamily expected) =>
      family == expected && port != 0 && !address.isWildcard;

  /// Encodes the endpoint variant, including IPv6 flow and scope metadata.
  ComponentValueData toWit() {
    final ipv6 = family == WASIIpAddressFamily.ipv6;
    return wit.variant(
      family.name,
      family.index,
      wit.record([
        wit.integerData(port),
        if (ipv6) wit.integerData(flowInfo),
        address._tuple,
        if (ipv6) wit.integerData(scopeId),
      ]),
    );
  }
}

/// Reads the tagged address family.
WASIIpAddressFamily? socketFamily(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.enumeration) {
    return null;
  }
  if (value.label == 'ipv4' || (value.label == null && value.index == 0)) {
    return WASIIpAddressFamily.ipv4;
  }
  if (value.label == 'ipv6' || (value.label == null && value.index == 1)) {
    return WASIIpAddressFamily.ipv6;
  }
  return null;
}

/// Decodes a socket endpoint, checking tuple lengths and integer bounds.
WASIIpSocketAddress? socketAddress(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.variant ||
      value.associatedValue == null) {
    return null;
  }
  final record = value.associatedValue!;
  if (record.kind != ComponentValueDataKind.record) return null;
  if (value.label == 'ipv4' || (value.label == null && value.index == 0)) {
    if (record.items.length != 2) return null;
    final port = _int(record.items[0]);
    final parts = _tupleInts(record.items[1], 4, 0xff);
    if (port == null || port < 0 || port > 0xffff || parts == null) return null;
    return WASIIpSocketAddress.ipv4(
      port: port,
      a: parts[0],
      b: parts[1],
      c: parts[2],
      d: parts[3],
    );
  }
  if (value.label == 'ipv6' || (value.label == null && value.index == 1)) {
    if (record.items.length != 4) return null;
    final port = _int(record.items[0]);
    final flowInfo = _int(record.items[1]);
    final parts = _tupleInts(record.items[2], 8, 0xffff);
    final scopeId = _int(record.items[3]);
    if (port == null ||
        port < 0 ||
        port > 0xffff ||
        flowInfo == null ||
        flowInfo < 0 ||
        flowInfo > 0xffffffff ||
        parts == null ||
        scopeId == null ||
        scopeId < 0 ||
        scopeId > 0xffffffff) {
      return null;
    }
    return WASIIpSocketAddress.ipv6(
      port: port,
      a: parts[0],
      b: parts[1],
      c: parts[2],
      d: parts[3],
      e: parts[4],
      f: parts[5],
      g: parts[6],
      h: parts[7],
      flowInfo: flowInfo,
      scopeId: scopeId,
    );
  }
  return null;
}

/// Distinguishes a missing endpoint from an invalid option or address.
({bool valid, WASIIpSocketAddress? address}) optionalSocketAddress(
  Object? value,
) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.option) {
    return (valid: false, address: null);
  }
  final isSome = wit.optionIsSome(value);
  if (!isSome) {
    return (valid: true, address: null);
  }
  final address = socketAddress(value.associatedValue);
  return address == null
      ? (valid: false, address: null)
      : (valid: true, address: address);
}

int? _int(ComponentValueData value) {
  if (value.kind != ComponentValueDataKind.integer) return null;
  return switch (value.integer) {
    int n => n,
    BigInt n when !n.isNegative && n.bitLength <= 32 => n.toInt(),
    _ => null,
  };
}

List<int>? _tupleInts(Object? value, int count, int max) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.tuple ||
      value.items.length != count) {
    return null;
  }
  final result = <int>[];
  for (final item in value.items) {
    final part = _int(item);
    if (part == null || part < 0 || part > max) return null;
    result.add(part);
  }
  return result;
}

/// Decodes a datagram payload, returning null for malformed input.
Uint8List? datagramBytes(Object? value) {
  if (value is! ComponentValueData ||
      value.kind != ComponentValueDataKind.list) {
    return null;
  }
  final result = Uint8List(value.items.length);
  var i = 0;
  for (final item in value.items) {
    final byte = _int(item);
    if (byte == null || byte < 0 || byte > 0xff) return null;
    result[i++] = byte;
  }
  return result;
}

/// States used by the split-phase and asynchronous TCP interfaces.
enum TcpState {
  /// No address reservation.
  unbound,

  /// A reservation is pending.
  binding,

  /// A local address has been reserved.
  bound,

  /// A connection is pending.
  connecting,

  /// A listener is pending.
  listeningStarting,

  /// Accepts incoming connections.
  listening,

  /// Owns a connected byte stream.
  connected,

  /// No further operations are available.
  closed,
}

/// A TCP reservation transfers to exactly one listener or connection.
abstract base class TcpEndpoint {
  /// Creates a socket without opening a system endpoint.
  TcpEndpoint(this.family);

  /// An accepted socket inherits an independent snapshot of its listener.
  TcpEndpoint.accepted(TcpEndpoint source, WASITcpConnection connection)
    : family = source.family,
      state = TcpState.connected,
      localAddress = connection.localAddress,
      remoteAddress = connection.remoteAddress,
      _options = source._options;

  /// Address family fixed at creation.
  final WASIIpAddressFamily family;

  /// Current stage of the bind, listen or connect operation.
  TcpState state = TcpState.unbound;

  /// Local address assigned by the backend.
  WASIIpSocketAddress? localAddress;

  /// Remote address of an established connection.
  WASIIpSocketAddress? remoteAddress;

  /// Bind operation awaiting completion.
  WASISocketOperation<WASITcpBinding>? pendingBind;

  /// Listen operation awaiting completion.
  WASISocketOperation<WASITcpListener<WASITcpConnection>>? pendingListen;

  /// Connect operation awaiting completion.
  WASISocketOperation<WASITcpConnection>? pendingConnect;

  /// Reserved endpoint, consumed by listen or connect.
  WASITcpBinding? binding;

  /// Active accept queue.
  WASITcpListener<WASITcpConnection>? listener;

  /// Transport owned by the socket or by its streams.
  WASITcpConnection? get connection;

  /// Requested size of the initial accept queue.
  BigInt listenBacklog = BigInt.from(128);

  static final _defaults = WASITcpSocketOptions(
    keepAliveEnabled: false,
    keepAliveIdle: BigInt.from(7200000000000),
    keepAliveInterval: BigInt.from(75000000000),
    keepAliveCount: 9,
    hopLimit: 64,
    receiveBufferSize: BigInt.from(65536),
    sendBufferSize: BigInt.from(65536),
  );
  WASITcpSocketOptions _options = _defaults;

  /// Publishes the new values only after the backend accepts them.
  String? applyOptions(
    WASISocketsBackend backend, {
    WASITcpSocketOptions? options,
    WASITcpConnection? connection,
    WASITcpListener<WASITcpConnection>? listener,
  }) {
    final next = options ?? _options;
    if (backend case final WASISocketOptionsBackend transport
        when transport.supportsTcpSocketOptions) {
      final error = transport.applyTcpSocketOptions(
        options: next,
        connection: connection ?? this.connection,
        listener: listener ?? this.listener,
      );
      if (error != null) return error;
    }
    _options = next;
    return null;
  }
}

/// UDP binding and datagram options shared across component interfaces.
abstract base class UdpEndpoint {
  /// Creates a datagram socket without binding it.
  UdpEndpoint(this.family);

  /// Address family fixed at creation.
  final WASIIpAddressFamily family;

  /// Local address assigned by the backend.
  WASIIpSocketAddress? localAddress;

  /// Current peer for a connected socket.
  WASIIpSocketAddress? remoteAddress;

  /// Bind operation awaiting completion.
  WASISocketOperation<WASIUdpBinding>? pendingBind;

  /// Active datagram transport.
  WASIUdpBinding? binding;

  /// Whether the socket can no longer perform guest operations.
  bool closed = false;

  static final _defaults = WASIUdpSocketOptions(
    hopLimit: 64,
    receiveBufferSize: BigInt.from(65536),
    sendBufferSize: BigInt.from(65536),
  );
  WASIUdpSocketOptions _options = _defaults;

  /// Applies the initial options at bind or updates an active endpoint.
  String? applyOptions(
    WASISocketsBackend backend, {
    WASIUdpSocketOptions? options,
    WASIUdpBinding? binding,
  }) {
    final next = options ?? _options;
    if (backend case final WASISocketOptionsBackend transport
        when transport.supportsUdpSocketOptions) {
      final error = transport.applyUdpSocketOptions(
        options: next,
        binding: binding ?? this.binding,
      );
      if (error != null) return error;
    }
    _options = next;
    return null;
  }
}

/// Adapts typed option values to each version's resource and error types.
final class SocketOptionBindings {
  /// Uses the owning host's socket lookup and error representation.
  SocketOptionBindings(
    this._backend,
    this._tcp,
    this._udp,
    this._error, {
    required String invalidHandle,
  }) : _invalidHandle = invalidHandle;

  final WASISocketsBackend _backend;
  final TcpEndpoint? Function(int) _tcp;
  final UdpEndpoint? Function(int) _udp;
  final ComponentValueData Function(String) _error;
  final String _invalidHandle;

  /// The initial backlog can change until the listen operation starts.
  ComponentValueData setBacklog(List<Object?> args) {
    final socket = _tcp(wit.handle(args[0]));
    if (socket == null) return _error(_invalidHandle);
    if (socket.state == TcpState.closed ||
        socket.state == TcpState.connecting ||
        socket.state == TcpState.connected) {
      return _error('invalid-state');
    }
    final value = wit.u64(args[1]);
    if (value == BigInt.zero) return _error('invalid-argument');
    if (socket.pendingListen != null || socket.state == TcpState.listening) {
      return _error('not-supported');
    }
    socket.listenBacklog = value;
    return wit.ok();
  }

  ComponentValueData _tcpOption(
    List<Object?> args,
    ComponentValueData Function(TcpEndpoint) use,
  ) {
    final socket = _tcp(wit.handle(args.first));
    if (socket == null) return _error(_invalidHandle);
    if (socket.state == TcpState.closed) return _error('invalid-state');
    if (_backend case WASISocketOptionsBackend(
      supportsTcpSocketOptions: false,
    )) {
      return _error('not-supported');
    }
    return use(socket);
  }

  /// Reads the current value for a TCP option.
  ComponentValueData getTcp(List<Object?> args, TcpOption option) =>
      _tcpOption(args, (socket) {
        final o = socket._options;
        return wit.ok(switch (option) {
          TcpOption.keepAliveEnabled => wit.booleanData(o.keepAliveEnabled),
          TcpOption.keepAliveIdle => wit.integerData(o.keepAliveIdle),
          TcpOption.keepAliveInterval => wit.integerData(o.keepAliveInterval),
          TcpOption.keepAliveCount => wit.integerData(o.keepAliveCount),
          TcpOption.hopLimit => wit.integerData(o.hopLimit),
          TcpOption.receiveBufferSize => wit.integerData(o.receiveBufferSize),
          TcpOption.sendBufferSize => wit.integerData(o.sendBufferSize),
        });
      });

  /// Commits a validated option change to a TCP endpoint.
  ComponentValueData setTcp(
    List<Object?> args,
    TcpOption option,
  ) => _tcpOption(args, (socket) {
    final previous = socket._options;
    final value = switch (option) {
      TcpOption.keepAliveEnabled => args[1] as bool,
      TcpOption.hopLimit => wit.u8(args[1]),
      TcpOption.keepAliveCount => wit.u32(args[1]),
      TcpOption.keepAliveIdle ||
      TcpOption.keepAliveInterval ||
      TcpOption.receiveBufferSize ||
      TcpOption.sendBufferSize => wit.u64(args[1]),
    };
    if (value == 0 || value == BigInt.zero) return _error('invalid-argument');
    final next = WASITcpSocketOptions(
      keepAliveEnabled: option == TcpOption.keepAliveEnabled
          ? value as bool
          : previous.keepAliveEnabled,
      keepAliveIdle: option == TcpOption.keepAliveIdle
          ? value as BigInt
          : previous.keepAliveIdle,
      keepAliveInterval: option == TcpOption.keepAliveInterval
          ? value as BigInt
          : previous.keepAliveInterval,
      keepAliveCount: option == TcpOption.keepAliveCount
          ? value as int
          : previous.keepAliveCount,
      hopLimit: option == TcpOption.hopLimit ? value as int : previous.hopLimit,
      receiveBufferSize: option == TcpOption.receiveBufferSize
          ? value as BigInt
          : previous.receiveBufferSize,
      sendBufferSize: option == TcpOption.sendBufferSize
          ? value as BigInt
          : previous.sendBufferSize,
    );
    final error = socket.applyOptions(_backend, options: next);
    return error == null ? wit.ok() : _error(error);
  });

  ComponentValueData _udpOption(
    List<Object?> args,
    ComponentValueData Function(UdpEndpoint) use,
  ) {
    final socket = _udp(wit.handle(args.first));
    if (socket == null) return _error(_invalidHandle);
    if (socket.closed) return _error('invalid-state');
    if (_backend case WASISocketOptionsBackend(
      supportsUdpSocketOptions: false,
    )) {
      return _error('not-supported');
    }
    return use(socket);
  }

  /// Reads the current value for a UDP option.
  ComponentValueData getUdp(List<Object?> args, UdpOption option) =>
      _udpOption(args, (socket) {
        final o = socket._options;
        return wit.ok(switch (option) {
          UdpOption.hopLimit => wit.integerData(o.hopLimit),
          UdpOption.receiveBufferSize => wit.integerData(o.receiveBufferSize),
          UdpOption.sendBufferSize => wit.integerData(o.sendBufferSize),
        });
      });

  /// Commits a validated option change to a UDP endpoint.
  ComponentValueData setUdp(
    List<Object?> args,
    UdpOption option,
  ) => _udpOption(args, (socket) {
    final previous = socket._options;
    final value = switch (option) {
      UdpOption.hopLimit => wit.u8(args[1]),
      UdpOption.receiveBufferSize ||
      UdpOption.sendBufferSize => wit.u64(args[1]),
    };
    if (value == 0 || value == BigInt.zero) return _error('invalid-argument');
    final next = WASIUdpSocketOptions(
      hopLimit: option == UdpOption.hopLimit ? value as int : previous.hopLimit,
      receiveBufferSize: option == UdpOption.receiveBufferSize
          ? value as BigInt
          : previous.receiveBufferSize,
      sendBufferSize: option == UdpOption.sendBufferSize
          ? value as BigInt
          : previous.sendBufferSize,
    );
    final error = socket.applyOptions(_backend, options: next);
    return error == null ? wit.ok() : _error(error);
  });
}

/// TCP options for the versioned socket method names.
enum TcpOption {
  /// Whether keepalive probes are enabled.
  keepAliveEnabled,

  /// Idle time before the first probe, in nanoseconds.
  keepAliveIdle,

  /// Time between probes, in nanoseconds.
  keepAliveInterval,

  /// Unanswered probes before disconnection.
  keepAliveCount,

  /// Unicast hop limit.
  hopLimit,

  /// Requested receive buffer size in bytes.
  receiveBufferSize,

  /// Requested send buffer size in bytes.
  sendBufferSize,
}

/// UDP options for the versioned socket method names.
enum UdpOption {
  /// Unicast hop limit.
  hopLimit,

  /// Requested receive buffer size in bytes.
  receiveBufferSize,

  /// Requested send buffer size in bytes.
  sendBufferSize,
}
