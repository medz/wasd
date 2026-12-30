import 'dart:async';
import 'dart:collection';
import 'dart:io' as io;

import '../sockets.dart';

/// Resolves a normalized DNS name with the system resolver.
Future<Iterable<WASIIpAddress>> resolveNativeAddresses(String name) async {
  try {
    final addresses = await io.InternetAddress.lookup(name);
    return <WASIIpAddress>[
      for (final address in addresses) socketEndpoint(address, 0).address,
    ];
  } on Object catch (error, stackTrace) {
    Error.throwWithStackTrace(
      WASIAddressResolverError(resolverErrorCode(error)),
      stackTrace,
    );
  }
}

/// Converts an endpoint without losing address metadata.
io.InternetAddress nativeInternetAddress(WASIIpSocketAddress address) {
  if (address.family == WASIIpAddressFamily.ipv6 &&
      (address.flowInfo != 0 || address.scopeId != 0)) {
    throw UnsupportedError(
      'dart:io cannot preserve IPv6 flow info or a numeric scope id',
    );
  }
  return io.InternetAddress(address.host);
}

/// Preserves the address and port reported by a native socket.
WASIIpSocketAddress socketEndpoint(io.InternetAddress address, int port) {
  final bytes = address.rawAddress;
  if (bytes.length == 4) {
    return WASIIpSocketAddress.ipv4(
      port: port,
      a: bytes[0],
      b: bytes[1],
      c: bytes[2],
      d: bytes[3],
    );
  }
  return WASIIpSocketAddress.ipv6(
    port: port,
    a: _u16(bytes, 0),
    b: _u16(bytes, 2),
    c: _u16(bytes, 4),
    d: _u16(bytes, 6),
    e: _u16(bytes, 8),
    f: _u16(bytes, 10),
    g: _u16(bytes, 12),
    h: _u16(bytes, 14),
  );
}

/// Excludes IPv4-mapped datagrams received on a dual-stack IPv6 socket.
bool matchesAddressFamily(
  io.InternetAddress address,
  WASIIpAddressFamily family,
) {
  final bytes = address.rawAddress;
  if (family == WASIIpAddressFamily.ipv4) return bytes.length == 4;
  if (bytes.length != 16) return false;
  for (var index = 0; index < 10; index++) {
    if (bytes[index] != 0) return true;
  }
  return bytes[10] != 0xff || bytes[11] != 0xff;
}

int _u16(List<int> bytes, int offset) =>
    (bytes[offset] << 8) | bytes[offset + 1];

/// Maps native socket errors to portable WASI labels.
String socketErrorCode(Object error) {
  if (error is UnsupportedError) return 'not-supported';
  if (error is ArgumentError) return 'invalid-argument';
  if (error is io.SocketException) {
    return _socketErrnoCode(error.osError?.errorCode) ?? 'other';
  }
  if (error is io.OSError) {
    return _socketErrnoCode(error.errorCode) ?? 'other';
  }
  return 'other';
}

/// Maps a Dart resolver failure to its WASI error code.
String resolverErrorCode(Object error) {
  final message = error.toString().toLowerCase();
  if (message.contains('temporary failure') ||
      message.contains('try again') ||
      message.contains('eai_again')) {
    return 'temporary-resolver-failure';
  }
  if (message.contains('non-recoverable') ||
      message.contains('nonrecoverable') ||
      message.contains('permanent failure') ||
      message.contains('eai_fail')) {
    return 'permanent-resolver-failure';
  }
  if (message.contains('name or service not known') ||
      message.contains('nodename nor servname') ||
      message.contains('no address associated') ||
      message.contains('eai_noname') ||
      message.contains('eai_nodata') ||
      message.contains('eai_addrfamily')) {
    return 'name-unresolvable';
  }

  if (error is io.SocketException) {
    final code = error.osError?.errorCode;
    if (io.Platform.isWindows) {
      return switch (code) {
        11002 => 'temporary-resolver-failure',
        11003 => 'permanent-resolver-failure',
        11001 || 11004 => 'name-unresolvable',
        10013 => 'access-denied',
        _ => 'name-unresolvable',
      };
    }
    if (io.Platform.isMacOS || io.Platform.isIOS) {
      return switch (code) {
        2 => 'temporary-resolver-failure',
        4 => 'permanent-resolver-failure',
        8 => 'name-unresolvable',
        _ => 'name-unresolvable',
      };
    }
    return switch (code) {
      -3 => 'temporary-resolver-failure',
      -4 => 'permanent-resolver-failure',
      -2 || -5 => 'name-unresolvable',
      13 => 'access-denied',
      _ => 'name-unresolvable',
    };
  }
  return 'name-unresolvable';
}

String? _socketErrnoCode(int? code) {
  if (code == null) return null;
  if (io.Platform.isWindows) {
    return switch (code) {
      10013 => 'access-denied',
      10022 => 'invalid-argument',
      10045 => 'not-supported',
      10048 => 'address-in-use',
      10049 => 'address-not-bindable',
      10050 || 10051 || 10065 => 'remote-unreachable',
      10053 => 'connection-aborted',
      10054 => 'connection-reset',
      10055 => 'out-of-memory',
      10060 => 'timeout',
      10061 => 'connection-refused',
      _ => null,
    };
  }
  final darwin = io.Platform.isMacOS || io.Platform.isIOS;
  if (darwin) {
    return switch (code) {
      12 => 'out-of-memory',
      1 || 13 => 'access-denied',
      22 => 'invalid-argument',
      32 => 'connection-broken',
      45 => 'not-supported',
      48 => 'address-in-use',
      49 => 'address-not-bindable',
      51 || 65 => 'remote-unreachable',
      53 => 'connection-aborted',
      54 => 'connection-reset',
      60 => 'timeout',
      61 => 'connection-refused',
      _ => null,
    };
  }
  return switch (code) {
    12 => 'out-of-memory',
    1 || 13 => 'access-denied',
    22 => 'invalid-argument',
    32 => 'connection-broken',
    95 => 'not-supported',
    98 => 'address-in-use',
    99 => 'address-not-bindable',
    101 || 113 => 'remote-unreachable',
    103 => 'connection-aborted',
    104 => 'connection-reset',
    110 => 'timeout',
    111 => 'connection-refused',
    _ => null,
  };
}

/// Starts an OS operation and transfers a successful resource to the binding.
WASISocketOperation<T> startSocketOperation<T>(
  Future<T> Function() open, {
  required void Function(T value) dispose,
  void Function()? cancel,
}) {
  Future<WASISocketResult<T>> run() async {
    try {
      return WASISocketResult<T>.ok(await open());
    } on Object catch (error) {
      return WASISocketResult<T>.error(socketErrorCode(error));
    }
  }

  return WASISocketOperation<T>.pending(
    run(),
    disposeValue: dispose,
    cancel: cancel,
  );
}

/// Opens a cancellable TCP connection, including drops before task creation.
WASISocketOperation<T> connectTcp<T>(
  WASIIpSocketAddress remote,
  WASIIpSocketAddress? local, {
  required T Function(io.Socket socket) connect,
  required void Function(T connection) dispose,
}) {
  io.ConnectionTask<io.Socket>? task;
  var cancelled = false;
  return startSocketOperation(
    () async {
      final started = await io.Socket.startConnect(
        nativeInternetAddress(remote),
        remote.port,
        sourceAddress: local == null ? null : nativeInternetAddress(local),
        sourcePort: local?.port ?? 0,
      );
      task = started;
      if (cancelled) started.cancel();
      final socket = await started.socket;
      try {
        return connect(socket);
      } on Object {
        socket.destroy();
        rethrow;
      }
    },
    dispose: dispose,
    cancel: () {
      cancelled = true;
      task?.cancel();
    },
  );
}

/// A bounded listener that preserves pending connections on server shutdown.
final class NativeTcpListener<T> implements WASITcpListener<T> {
  /// Takes ownership of [server] and queues up to [backlog] connections.
  NativeTcpListener(
    this._server, {
    required int backlog,
    required T Function(io.Socket socket) connect,
    required void Function(T connection) dispose,
    void Function(T connection, WASITcpSocketOptions options)? applyOptions,
  }) : _dispose = dispose,
       _applyOptions = applyOptions,
       localAddress = socketEndpoint(_server.address, _server.port) {
    _subscription = _server.listen(
      (socket) {
        final T connection;
        try {
          connection = connect(socket);
        } on Object {
          socket.destroy();
          return;
        }
        final options = _options;
        if (options != null) {
          try {
            _applyOptions!(connection, options);
          } on Object {
            _dispose(connection);
            return;
          }
        }
        _connections.addLast(connection);
        if (_connections.length >= backlog) _subscription.pause();
        _notify();
      },
      onError: (Object _) => _terminate(closeServer: true),
      onDone: _terminate,
    );
  }

  final io.ServerSocket _server;
  final void Function(T connection) _dispose;
  final void Function(T connection, WASITcpSocketOptions options)?
  _applyOptions;
  late final StreamSubscription<io.Socket> _subscription;
  final _connections = ListQueue<T>();
  WASITcpSocketOptions? _options;
  Completer<void>? _ready;
  bool _closed = false;

  /// Whether the server has stopped accepting connections.
  bool get isClosed => _closed;

  @override
  final WASIIpSocketAddress localAddress;

  /// Updates both queued and future connections.
  void applyOptions(WASITcpSocketOptions options) {
    final apply = _applyOptions;
    if (apply == null) throw UnsupportedError('TCP options are unavailable');
    for (final connection in _connections) {
      apply(connection, options);
    }
    _options = options;
  }

  @override
  bool get canAccept => _connections.isNotEmpty || _closed;

  @override
  Future<void> waitAccept() =>
      canAccept ? Future<void>.value() : (_ready ??= Completer<void>()).future;

  @override
  WASISocketResult<T> accept() {
    if (_connections.isEmpty) {
      return WASISocketResult<T>.error(
        _closed ? 'connection-aborted' : 'would-block',
      );
    }
    final connection = _connections.removeFirst();
    if (_subscription.isPaused && !_closed) _subscription.resume();
    return WASISocketResult<T>.ok(connection);
  }

  @override
  void close() {
    _terminate(closeServer: true);
    while (_connections.isNotEmpty) {
      _dispose(_connections.removeFirst());
    }
  }

  void _terminate({bool closeServer = false}) {
    if (_closed) return;
    _closed = true;
    if (closeServer) {
      unawaited(_subscription.cancel());
      unawaited(_server.close());
    }
    _notify();
  }

  void _notify() {
    _ready?.complete();
    _ready = null;
  }
}

/// Opens an IPv4 or IPv6 UDP endpoint and transfers it to a profile binding.
WASISocketOperation<WASIUdpBinding> bindUdp(WASIIpSocketAddress local) =>
    startSocketOperation(() async {
      final socket = await io.RawDatagramSocket.bind(
        nativeInternetAddress(local),
        local.port,
      );
      try {
        return NativeDatagramSocket(socket);
      } on Object {
        socket.close();
        rethrow;
      }
    }, dispose: (binding) => binding.close());

/// Bounded, event-driven UDP endpoint shared by polling and async bindings.
final class NativeDatagramSocket implements WASIUdpBinding {
  /// Takes ownership of [socket] and starts receiving events.
  NativeDatagramSocket(this.socket)
    : localAddress = socketEndpoint(socket.address, socket.port) {
    _subscription = socket.listen(
      _onEvent,
      onError: (Object _) => close(),
      onDone: _terminate,
    );
  }

  /// Underlying descriptor for native option handling.
  final io.RawDatagramSocket socket;

  /// Bound local address including the port assigned by the OS.
  @override
  final WASIIpSocketAddress localAddress;

  late final StreamSubscription<io.RawSocketEvent> _subscription;
  static const int _maxQueuedDatagrams = 256;
  final _datagrams = ListQueue<WASIDatagram>();
  Completer<void>? _readable;
  Completer<void>? _writable;
  bool _closed = false;
  bool _canSend = true;

  /// Whether the endpoint has terminated.
  @override
  bool get isClosed => _closed;

  /// Whether a read can make progress.
  @override
  bool get canReceive => _datagrams.isNotEmpty || _closed;

  /// Whether a write can make progress.
  @override
  bool get canSend => !_closed && _canSend;

  /// Waits for data or shutdown.
  @override
  Future<void> waitReceive() => canReceive
      ? Future<void>.value()
      : (_readable ??= Completer<void>()).future;

  /// Waits for available write capacity or shutdown.
  @override
  Future<void> waitSend() => canSend || _closed
      ? Future<void>.value()
      : (_writable ??= Completer<void>()).future;

  void _onEvent(io.RawSocketEvent event) {
    if (event == io.RawSocketEvent.read) {
      while (_datagrams.length < _maxQueuedDatagrams) {
        final datagram = socket.receive();
        if (datagram == null) break;
        if (!matchesAddressFamily(datagram.address, localAddress.family)) {
          continue;
        }
        _datagrams.addLast(
          WASIDatagram(
            data: datagram.data,
            remoteAddress: socketEndpoint(datagram.address, datagram.port),
          ),
        );
      }
      if (_datagrams.length == _maxQueuedDatagrams) {
        socket.readEventsEnabled = false;
      }
      if (_datagrams.isNotEmpty) {
        _readable?.complete();
        _readable = null;
      }
    } else if (event == io.RawSocketEvent.write) {
      _canSend = true;
      _writable?.complete();
      _writable = null;
    }
  }

  @override
  BigInt get sendCapacity => BigInt.from(64);

  /// Removes the oldest datagram and resumes reception when space opens.
  @override
  WASISocketResult<WASIDatagram?> tryReceive() {
    if (_closed) return const WASISocketResult.error('invalid-state');
    if (_datagrams.isEmpty) return const WASISocketResult.ok();
    final full = _datagrams.length == _maxQueuedDatagrams;
    final datagram = _datagrams.removeFirst();
    if (full) socket.readEventsEnabled = true;
    return WASISocketResult.ok(datagram);
  }

  /// Attempts one datagram. A blocked write arms the next writable event.
  @override
  WASISocketResult<void> trySend(WASIDatagram datagram) {
    if (_closed) return const WASISocketResult.error('invalid-state');
    if (!_canSend) return const WASISocketResult.error('would-block');
    final remote = datagram.remoteAddress;
    try {
      final written = socket.send(
        datagram.data,
        nativeInternetAddress(remote),
        remote.port,
      );
      if (written == datagram.data.length) return const WASISocketResult.ok();
      if (written != 0) {
        return const WASISocketResult.error('datagram-too-large');
      }
      _canSend = false;
      socket.writeEventsEnabled = true;
      return const WASISocketResult.error('would-block');
    } on Object catch (error) {
      return WASISocketResult.error(socketErrorCode(error));
    }
  }

  /// Closes the descriptor and wakes pending readers and writers.
  @override
  void close() {
    if (_closed) return;
    _terminate();
    unawaited(_subscription.cancel());
    socket.close();
  }

  void _terminate() {
    _closed = true;
    _datagrams.clear();
    _readable?.complete();
    _writable?.complete();
    _readable = null;
    _writable = null;
  }
}
