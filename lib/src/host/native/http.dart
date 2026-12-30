import 'dart:async';
import 'dart:io' as io;

import '../http.dart';

/// Common client configuration and ownership for the built-in transports.
abstract base class NativeHttpTransport {
  /// Use [provided] or create a dedicated client for the host.
  NativeHttpTransport(io.HttpClient? provided)
    : client = provided ?? io.HttpClient(),
      _owned = provided == null {
    client.autoUncompress = false;
    client.userAgent = null;
  }

  /// The client used for outbound requests.
  final io.HttpClient client;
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

/// Resolves the request target for the native HTTP client.
Uri? httpRequestUri(WASIHttpScheme? protocol, String? authority, String? path) {
  final scheme = protocol?.wireName.toLowerCase() ?? 'http';
  if (scheme != 'http' && scheme != 'https') {
    return null;
  }
  if (authority == null || authority.isEmpty) {
    return null;
  }
  final normalizedPath = path == null || path.isEmpty
      ? '/'
      : path.startsWith('/')
      ? path
      : '/$path';
  return Uri.tryParse('$scheme://$authority$normalizedPath');
}

/// Flattens all field instances without joining repeated values.
List<WASIHttpFieldEntry> httpResponseHeaders(io.HttpHeaders headers) {
  final entries = <WASIHttpFieldEntry>[];
  headers.forEach((name, values) {
    for (final value in values) {
      entries.add(WASIHttpFieldEntry(name, value.codeUnits));
    }
  });
  return entries;
}

/// Checks every timeout against the native timer limit.
bool httpTimeoutsSupported(WASIHttpRequestOptions? options) {
  if (options == null) {
    return true;
  }
  return <BigInt?>[
    options.connectTimeout,
    options.firstByteTimeout,
    options.betweenBytesTimeout,
  ].every(
    (timeout) => timeout == null || timeout <= NativeHttpTransport.maxTimeout,
  );
}

/// Maps platform socket failures to WASI HTTP errors.
String _socketHttpErrorCode(io.SocketException error) {
  final errorCode = error.osError?.errorCode;
  if (errorCode != null) {
    if (errorCode == _platformConnectionRefusedErrorCode) {
      return 'connection-refused';
    }
    if (errorCode == _platformConnectionTimeoutErrorCode) {
      return 'connection-timeout';
    }
    if (error.address == null && _isDnsErrorCode(errorCode)) {
      return 'DNS-error';
    }
  }

  final message = error.message.toLowerCase();
  if (message.contains('refused')) {
    return 'connection-refused';
  }
  if (message.contains('lookup') ||
      message.contains('nodename') ||
      message.contains('name resolution') ||
      message.contains('host not found') ||
      message.contains('no address associated')) {
    return 'DNS-error';
  }
  if (message.contains('timed out')) {
    return 'connection-timeout';
  }
  return 'destination-unavailable';
}

const Set<int> _linuxDnsErrorCodes = <int>{
  -11,
  -10,
  -8,
  -7,
  -6,
  -5,
  -4,
  -3,
  -2,
};
const Set<int> _darwinDnsErrorCodes = <int>{1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11};
const Set<int> _windowsDnsErrorCodes = <int>{11001, 11002, 11003, 11004};

int get _platformConnectionRefusedErrorCode => io.Platform.isWindows
    ? 10061
    : io.Platform.isMacOS || io.Platform.isIOS
    ? 61
    : 111;

int get _platformConnectionTimeoutErrorCode => io.Platform.isWindows
    ? 10060
    : io.Platform.isMacOS || io.Platform.isIOS
    ? 60
    : 110;

bool _isDnsErrorCode(int errorCode) {
  if (io.Platform.isWindows) {
    return _windowsDnsErrorCodes.contains(errorCode);
  }
  if (io.Platform.isMacOS || io.Platform.isIOS) {
    return _darwinDnsErrorCodes.contains(errorCode);
  }
  return _linuxDnsErrorCodes.contains(errorCode);
}

/// One native HTTP request and its cancellable response stream.
///
/// Opening can complete after a timeout or resource drop. The sole owner of
/// the request aborts it in either order, before any body can be written.
abstract base class NativeHttpExchange {
  io.HttpClientRequest? _request;
  bool _cancelled = false;

  /// Whether the guest abandoned this exchange or a phase failed.
  bool get isCancelled => _cancelled;

  /// Releases the response subscription owned by the profile.
  void cancelResponse();

  /// Called when the guest drops the resource that owns this exchange.
  void cancel() => _abort(StateError('WASI HTTP exchange was abandoned.'));

  void _abort(Object error, [StackTrace? stack]) {
    if (_cancelled) return;
    _cancelled = true;
    final request = _request;
    _request = null;
    if (request != null) _abortRequest(request, error, stack);
    cancelResponse();
  }

  void _abortRequest(
    io.HttpClientRequest request,
    Object error, [
    StackTrace? stack,
  ]) {
    try {
      request.abort(error, stack);
    } on Object {
      // Preserve the original transport failure.
    }
  }

  Future<void> _open(io.HttpClient client, String method, Uri uri) async {
    final request = await client.openUrl(method, uri);
    if (_cancelled) {
      _abortRequest(request, StateError('WASI HTTP exchange was abandoned.'));
    } else {
      _request = request;
    }
  }

  /// Performs the shared header and timeout phases, leaving body streaming
  /// and the response resource lifetime to the selected profile.
  Future<WASIHttpResult<T>> send<T>({
    required io.HttpClient client,
    required Uri uri,
    required WASIHttpMethod method,
    required WASIHttpFields headers,
    required WASIHttpRequestOptions? options,
    required Future<WASIHttpResult<void>> Function(io.HttpClientRequest)
    writeBody,
    required T Function(io.HttpClientResponse, Duration?) receive,
  }) async {
    try {
      final opening = _open(client, method.wireName, uri);
      final connect = NativeHttpTransport.duration(options?.connectTimeout);
      await (connect == null ? opening : opening.timeout(connect));
      final request = _request;
      if (request == null) return WASIHttpResult<T>.error('internal-error');

      request.followRedirects = false;
      for (final entry in headers.entries) {
        request.headers.add(entry.name, String.fromCharCodes(entry.value));
      }
      final body = await writeBody(request);
      if (!body.isOk) {
        _abort(io.HttpException(body.errorCode!));
        return WASIHttpResult<T>.error(body.errorCode!);
      }
      if (_cancelled) return WASIHttpResult<T>.error('internal-error');

      final firstByte = NativeHttpTransport.duration(options?.firstByteTimeout);
      final timer = firstByte == null ? null : (Stopwatch()..start());
      final closing = request.close();
      final response = await (firstByte == null
          ? closing
          : closing.timeout(
              firstByte,
              onTimeout: () => throw const HttpResponseTimeout(),
            ));
      _request = null;
      if (_cancelled) return WASIHttpResult<T>.error('internal-error');
      final remaining = firstByte == null ? null : firstByte - timer!.elapsed;
      return WASIHttpResult<T>.ok(
        receive(
          response,
          remaining != null && remaining.isNegative ? Duration.zero : remaining,
        ),
      );
    } on Object catch (error, stack) {
      _abort(error, stack);
      return WASIHttpResult<T>.error(httpTransportError(error));
    }
  }
}

/// A response header or body exceeded its allotted time.
final class HttpResponseTimeout implements Exception {
  /// Signals a response timeout separately from a connection failure.
  const HttpResponseTimeout();
}

/// Maps native connection and response failures to the common HTTP error set.
String httpTransportError(Object error) => switch (error) {
  HttpResponseTimeout() => 'HTTP-response-timeout',
  TimeoutException() => 'connection-timeout',
  io.HandshakeException() => 'TLS-protocol-error',
  io.SocketException() => _socketHttpErrorCode(error),
  io.HttpException() => 'HTTP-protocol-error',
  _ => 'internal-error',
};

/// The native client can report declared trailers but cannot read them.
bool responseDeclaresTrailers(io.HttpClientResponse response) {
  final declaration = response.headers[io.HttpHeaders.trailerHeader];
  return declaration != null && declaration.isNotEmpty;
}
