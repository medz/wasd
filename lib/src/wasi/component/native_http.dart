import 'dart:io';

/// Common client configuration and ownership for the built-in transports.
abstract base class NativeHttpTransport {
  /// Use [provided] or create a dedicated client for the host.
  NativeHttpTransport(HttpClient? provided)
    : client = provided ?? HttpClient(),
      _owned = provided == null {
    client.autoUncompress = false;
    client.userAgent = null;
  }

  /// The client used for outbound requests.
  final HttpClient client;
  bool _owned;

  /// Upper bound on an individual phase timeout, in nanoseconds.
  static final maxTimeout =
      BigInt.from(const Duration(days: 1).inMicroseconds) * BigInt.from(1000);

  /// Leaves clients supplied by the embedder open.
  void close({required bool force}) {
    if (!_owned) return;
    _owned = false;
    client.close(force: force);
  }

  /// Round up so the timer cannot fire before the requested duration.
  static Duration? duration(BigInt? nanos) {
    if (nanos == null) return null;
    if (nanos <= BigInt.zero) return Duration.zero;
    final micros = (nanos + BigInt.from(999)) ~/ BigInt.from(1000);
    return Duration(microseconds: micros.toInt());
  }
}
