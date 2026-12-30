import 'dart:async';
import 'dart:typed_data';

part 'sockets/dns.dart';

/// Network capabilities of the built-in WASI component hosts.
///
/// Access is opt-in on the Dart VM. A grant cannot add networking to a JS
/// runtime. Explicitly supplied hosts and callbacks retain their own policy.
enum WASINetworkAccess {
  /// System DNS lookups and TCP/UDP operations, including listening.
  sockets,

  /// Outgoing HTTP and HTTPS requests through the system HTTP client.
  http,
}

/// IP address family used by WASI sockets.
enum WASIIpAddressFamily {
  /// Internet Protocol version 4.
  ipv4,

  /// Internet Protocol version 6.
  ipv6,
}

/// An IPv4 or IPv6 address used by WASI sockets.
final class WASIIpAddress {
  /// Creates an IPv4 address.
  WASIIpAddress.ipv4(int a, int b, int c, int d)
    : family = WASIIpAddressFamily.ipv4,
      _parts = List<int>.unmodifiable(<int>[
        _part(a, 0xff, 'a'),
        _part(b, 0xff, 'b'),
        _part(c, 0xff, 'c'),
        _part(d, 0xff, 'd'),
      ]);

  /// Creates an IPv6 address from eight 16-bit segments.
  WASIIpAddress.ipv6(int a, int b, int c, int d, int e, int f, int g, int h)
    : family = WASIIpAddressFamily.ipv6,
      _parts = List<int>.unmodifiable(<int>[
        _part(a, 0xffff, 'a'),
        _part(b, 0xffff, 'b'),
        _part(c, 0xffff, 'c'),
        _part(d, 0xffff, 'd'),
        _part(e, 0xffff, 'e'),
        _part(f, 0xffff, 'f'),
        _part(g, 0xffff, 'g'),
        _part(h, 0xffff, 'h'),
      ]);

  WASIIpAddress._(this.family, Iterable<int> parts)
    : _parts = List<int>.unmodifiable(parts);

  /// Address family.
  final WASIIpAddressFamily family;

  final List<int> _parts;

  /// Four IPv4 octets or eight IPv6 16-bit segments.
  List<int> get parts => _parts;

  /// Text accepted by Dart networking APIs.
  String get host => family == WASIIpAddressFamily.ipv4
      ? _parts.join('.')
      : _parts.map((part) => part.toRadixString(16)).join(':');

  @override
  bool operator ==(Object other) =>
      other is WASIIpAddress &&
      family == other.family &&
      _listEquals(_parts, other._parts);

  @override
  int get hashCode => Object.hash(family, Object.hashAll(_parts));

  @override
  String toString() => host;

  /// Parses an IPv4 or IPv6 literal without performing DNS resolution.
  static WASIIpAddress? parse(String value) =>
      _parseIpv4Literal(value) ?? _parseIpv6Literal(value);
}

/// IP endpoint used by WASI TCP and UDP sockets.
final class WASIIpSocketAddress {
  /// Creates an IPv4 socket address.
  WASIIpSocketAddress.ipv4({
    required int port,
    required int a,
    required int b,
    required int c,
    required int d,
  }) : this._(
         address: WASIIpAddress.ipv4(a, b, c, d),
         port: _part(port, 0xffff, 'port'),
         flowInfo: 0,
         scopeId: 0,
       );

  /// Creates an IPv6 socket address.
  WASIIpSocketAddress.ipv6({
    required int port,
    required int a,
    required int b,
    required int c,
    required int d,
    required int e,
    required int f,
    required int g,
    required int h,
    int flowInfo = 0,
    int scopeId = 0,
  }) : this._(
         address: WASIIpAddress.ipv6(a, b, c, d, e, f, g, h),
         port: _part(port, 0xffff, 'port'),
         flowInfo: _part(flowInfo, 0xffffffff, 'flowInfo'),
         scopeId: _part(scopeId, 0xffffffff, 'scopeId'),
       );

  WASIIpSocketAddress._({
    required this.address,
    required this.port,
    required this.flowInfo,
    required this.scopeId,
  });

  /// IP address.
  final WASIIpAddress address;

  /// TCP or UDP port.
  final int port;

  /// IPv6 flow information, or zero for IPv4.
  final int flowInfo;

  /// IPv6 scope identifier, or zero for IPv4.
  final int scopeId;

  /// Address family.
  WASIIpAddressFamily get family => address.family;

  /// Host text accepted by Dart networking APIs.
  String get host => address.host;

  @override
  bool operator ==(Object other) =>
      other is WASIIpSocketAddress &&
      address == other.address &&
      port == other.port &&
      flowInfo == other.flowInfo &&
      scopeId == other.scopeId;

  @override
  int get hashCode => Object.hash(address, port, flowInfo, scopeId);

  @override
  String toString() =>
      family == WASIIpAddressFamily.ipv4 ? '$host:$port' : '[$host]:$port';
}

/// Result returned by a WASI sockets backend operation.
final class WASISocketResult<T> {
  /// Successful operation.
  const WASISocketResult.ok([this.value]) : errorCode = null;

  /// Failed operation with a stable `wasi:sockets` error label.
  const WASISocketResult.error(this.errorCode) : value = null;

  /// Success payload.
  final T? value;

  /// WIT error variant label on failure.
  final String? errorCode;

  /// Whether this result is successful.
  bool get isOk => errorCode == null;
}

/// A socket operation that can be polled or awaited by a WASI host.
final class WASISocketOperation<T> {
  /// Creates a completed operation without allocating a future.
  WASISocketOperation.completed(WASISocketResult<T> result)
    : _result = result,
      _ready = null;

  /// Starts tracking a pending result and its cancellation and cleanup hooks.
  WASISocketOperation.pending(
    Future<WASISocketResult<T>> future, {
    void Function(T value)? disposeValue,
    void Function()? cancel,
  }) : _ready = Completer<void>(),
       _disposeValue = disposeValue,
       _cancel = cancel {
    unawaited(
      future.then<void>(
        _complete,
        onError: (Object _) => _complete(WASISocketResult<T>.error('other')),
      ),
    );
  }

  final Completer<void>? _ready;
  WASISocketResult<T>? _result;
  void Function(T value)? _disposeValue;
  void Function()? _cancel;
  bool _disposed = false;

  /// Whether the result is available without blocking.
  bool get isReady => _result != null;

  /// Completed result, or null while pending or after disposal.
  WASISocketResult<T>? get resultOrNull => _result;

  /// Completes when the operation finishes or is dropped.
  Future<void> waitReady() => _ready?.future ?? Future<void>.value();

  /// Awaits the result. Dropping the operation invalidates outstanding waits.
  Future<WASISocketResult<T>> wait() async {
    if (_result == null) await waitReady();
    return _result ?? WASISocketResult<T>.error('invalid-state');
  }

  void _complete(WASISocketResult<T> result) {
    _cancel = null;
    if (_disposed) {
      _release(result);
    } else {
      _result = result;
      _ready!.complete();
    }
  }

  /// Cancels pending work and releases a completed or late success value once.
  void dispose({void Function(T value)? disposeValue}) {
    if (_disposed) return;
    _disposed = true;
    _disposeValue ??= disposeValue;
    final result = _result;
    if (result != null) {
      _result = null;
      _release(result);
    } else {
      _ready!.complete();
      _cancel?.call();
      _cancel = null;
    }
  }

  void _release(WASISocketResult<T> result) {
    final value = result.value;
    if (value != null) _disposeValue?.call(value);
    _disposeValue = null;
  }
}

/// A UDP payload and its peer, after resolving the connected address.
final class WASIDatagram {
  /// Creates a datagram.
  const WASIDatagram({required this.data, required this.remoteAddress});

  /// Payload bytes.
  final Uint8List data;

  /// Sender for an incoming datagram or destination for an outgoing one.
  final WASIIpSocketAddress remoteAddress;
}

/// Resolves a host name to preferred IP addresses.
typedef WASIAddressResolver =
    FutureOr<Iterable<WASIIpAddress>> Function(String name);

/// A standardized DNS failure returned by [WASIAddressResolver].
final class WASIAddressResolverError implements Exception {
  /// Creates a DNS failure with a stable `ip-name-lookup.error-code` label.
  const WASIAddressResolverError(this.errorCode);

  /// DNS error variant label.
  final String errorCode;
}

int _part(int value, int max, String name) {
  if (value < 0 || value > max) {
    throw RangeError.range(value, 0, max, name);
  }
  return value;
}

bool _listEquals(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  for (var i = 0; i < left.length; i++) {
    if (left[i] != right[i]) return false;
  }
  return true;
}

/// Effective TCP socket options supplied to a native endpoint.
final class WASITcpSocketOptions {
  /// Creates an immutable TCP option snapshot.
  const WASITcpSocketOptions({
    required this.keepAliveEnabled,
    required this.keepAliveIdle,
    required this.keepAliveInterval,
    required this.keepAliveCount,
    required this.hopLimit,
    required this.receiveBufferSize,
    required this.sendBufferSize,
  });

  /// Whether TCP keepalive is enabled.
  final bool keepAliveEnabled;

  /// Keepalive idle duration in nanoseconds.
  final BigInt keepAliveIdle;

  /// Keepalive interval in nanoseconds.
  final BigInt keepAliveInterval;

  /// Number of failed probes before termination.
  final int keepAliveCount;

  /// IPv4 TTL or IPv6 unicast hop limit.
  final int hopLimit;

  /// Requested receive buffer size.
  final BigInt receiveBufferSize;

  /// Requested send buffer size.
  final BigInt sendBufferSize;
}

/// Effective UDP socket options supplied to a native endpoint.
final class WASIUdpSocketOptions {
  /// Creates an immutable UDP option snapshot.
  const WASIUdpSocketOptions({
    required this.hopLimit,
    required this.receiveBufferSize,
    required this.sendBufferSize,
  });

  /// IPv4 TTL or IPv6 unicast hop limit.
  final int hopLimit;

  /// Requested receive buffer size.
  final BigInt receiveBufferSize;

  /// Requested send buffer size.
  final BigInt sendBufferSize;
}

/// A nonblocking listener. Each accepted connection transfers to the caller.
abstract interface class WASITcpListener<T> {
  /// Bound local address.
  WASIIpSocketAddress get localAddress;

  /// Whether [accept] can make progress.
  bool get canAccept;

  /// Completes when accepting can make progress or the listener closes.
  Future<void> waitAccept();

  /// Accepts one queued connection.
  WASISocketResult<T> accept();

  /// Releases the listener and any connections still in its queue.
  void close();
}

/// OS-backed reservation created by `tcp-socket.bind`.
///
/// A backend consumes this reservation when starting `listen` or a bound
/// `connect`. Dropping the owning socket closes an unconsumed reservation.
abstract interface class WASITcpBinding {
  /// Address selected by the operating system, including an ephemeral port.
  WASIIpSocketAddress get localAddress;

  /// Releases the reserved endpoint.
  void close();
}

/// A connected byte transport with independent send and receive halves.
abstract interface class WASITcpConnection {
  /// Bound local address, including the port chosen by the operating system.
  WASIIpSocketAddress get localAddress;

  /// Connected peer.
  WASIIpSocketAddress get remoteAddress;

  /// Pumps received bytes until EOF, failure or [closeReceive].
  ///
  /// Called once. Await [accept] before reading again or reusing the buffer.
  /// The callback must consume the bytes before its future completes.
  Future<WASISocketResult<void>> receive(
    Future<void> Function(Uint8List bytes) accept,
  );

  /// Sends a chunk, completing when the transport accepts the entire chunk.
  FutureOr<WASISocketResult<void>> write(Uint8List bytes);

  /// Flushes and closes the send half without interrupting reads.
  FutureOr<WASISocketResult<void>> finishSend();

  /// Stops delivery without interrupting writes.
  void closeReceive();

  /// Releases the connection and cancels pending I/O.
  void close();
}

/// Bound UDP socket returned by a sockets backend.
abstract interface class WASIUdpBinding {
  /// Bound local address.
  WASIIpSocketAddress get localAddress;

  /// Whether the underlying endpoint has terminated permanently.
  bool get isClosed;

  /// Maximum datagrams that one send permit may cover.
  BigInt get sendCapacity;

  /// True when a datagram or a terminal result can be read.
  bool get canReceive;

  /// True when a write can make progress.
  bool get canSend;

  /// Waits for readable data or closure.
  Future<void> waitReceive();

  /// Waits for writable capacity or closure.
  Future<void> waitSend();

  /// Consumes one datagram or returns a successful null when the queue is empty.
  WASISocketResult<WASIDatagram?> tryReceive();

  /// Attempts a send. Returns 'would-block' when the socket is not writable.
  WASISocketResult<void> trySend(WASIDatagram datagram);

  /// Closes the binding.
  void close();
}

/// TCP and UDP operations shared by polling and asynchronous hosts.
abstract interface class WASISocketsBackend {
  /// Reserves a TCP endpoint.
  WASISocketOperation<WASITcpBinding> startTcpBind(
    WASIIpSocketAddress localAddress,
  );

  /// Connects a TCP endpoint, consuming [binding] when one is supplied.
  WASISocketOperation<WASITcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
    WASITcpBinding? binding,
  });

  /// Starts a TCP listener, consuming [binding] when one is supplied.
  WASISocketOperation<WASITcpListener<WASITcpConnection>> startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
    WASITcpBinding? binding,
  });

  /// Binds a UDP endpoint.
  WASISocketOperation<WASIUdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  );
}

/// Optional capability marker for socket options.
///
/// Backends that cannot faithfully apply kernel options should implement this
/// interface and return false instead of accepting an in-memory-only setting.
abstract interface class WASISocketOptionsBackend {
  /// Whether TCP option getters and setters are faithfully implemented.
  bool get supportsTcpSocketOptions;

  /// Whether UDP option getters and setters are faithfully implemented.
  bool get supportsUdpSocketOptions;

  /// Applies TCP options to an active connection or listener.
  String? applyTcpSocketOptions({
    required WASITcpSocketOptions options,
    WASITcpConnection? connection,
    WASITcpListener<WASITcpConnection>? listener,
  });

  /// Applies UDP options to an active binding.
  String? applyUdpSocketOptions({
    required WASIUdpSocketOptions options,
    WASIUdpBinding? binding,
  });
}

/// Default backend when the guest has no system network access.
final class WASIUnsupportedSocketsBackend implements WASISocketsBackend {
  /// Rejects all socket operations.
  const WASIUnsupportedSocketsBackend();

  WASISocketOperation<T> _unsupported<T>() =>
      WASISocketOperation.completed(WASISocketResult<T>.error('not-supported'));

  @override
  WASISocketOperation<WASITcpBinding> startTcpBind(
    WASIIpSocketAddress localAddress,
  ) => _unsupported();

  @override
  WASISocketOperation<WASITcpConnection> startTcpConnect({
    required WASIIpSocketAddress remoteAddress,
    WASIIpSocketAddress? localAddress,
    WASITcpBinding? binding,
  }) => _unsupported();

  @override
  WASISocketOperation<WASITcpListener<WASITcpConnection>> startTcpListen({
    required WASIIpSocketAddress localAddress,
    required BigInt backlog,
    WASITcpBinding? binding,
  }) => _unsupported();

  @override
  WASISocketOperation<WASIUdpBinding> startUdpBind(
    WASIIpSocketAddress localAddress,
  ) => _unsupported();
}

/// Limits pending accepts in the kernel and guest queue.
int boundedTcpBacklog(BigInt backlog) {
  const max = 4096;
  return backlog > BigInt.from(max) ? max : backlog.toInt();
}
