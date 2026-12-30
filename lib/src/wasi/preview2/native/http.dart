import 'dart:async';
import 'dart:io' as io;

import '../../../host/http.dart';
import '../../../host/native/http.dart';
import '../http.dart';
import '../io.dart';

/// Preview2 HTTP host backed by `dart:io`.
final class WASIPreview2NativeHttpHost extends WASIPreview2HttpHost {
  /// Creates a native HTTP host. An injected [client] remains caller-owned.
  WASIPreview2NativeHttpHost({
    super.table,
    super.pollHost,
    super.streamsHost,
    io.HttpClient? client,
  }) : super(
         backend: _NativeHttpBackend(client),
         maximumRequestTimeoutNanos: NativeHttpTransport.maxTimeout,
       );

  @override
  void close({bool force = false}) =>
      (backend as _NativeHttpBackend).close(force: force);
}

final class _NativeHttpBackend extends NativeHttpTransport
    implements WASIPreview2HttpBackend {
  _NativeHttpBackend(super.provided);

  @override
  WASIHttpResult<WASIPreview2HttpFutureIncomingResponse> handle(
    WASIPreview2HttpOutgoingRequest request,
    WASIHttpRequestOptions? options,
  ) {
    if (!httpTimeoutsSupported(options)) {
      return const WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.error(
        'configuration-error',
      );
    }
    final uri = httpRequestUri(
      request.scheme,
      request.authority,
      request.pathWithQuery,
    );
    if (uri == null) {
      return const WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.error(
        'HTTP-request-URI-invalid',
      );
    }
    final body = request.bodyResource;
    body?.rejectTrailersWith(_trailersUnsupportedError);
    if (body != null && body.isFinished && body.trailers != null) {
      return const WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.error(
        _trailersUnsupportedError,
      );
    }
    final exchange = _NativeHttpExchange();
    return WASIHttpResult<WASIPreview2HttpFutureIncomingResponse>.ok(
      WASIPreview2HttpFutureIncomingResponse(
        _send(request, uri, options, exchange),
        onDrop: exchange.cancel,
      ),
    );
  }

  Future<WASIHttpResult<WASIPreview2HttpIncomingResponse>> _send(
    WASIPreview2HttpOutgoingRequest request,
    Uri uri,
    WASIHttpRequestOptions? options,
    _NativeHttpExchange exchange,
  ) => exchange.send(
    client: client,
    uri: uri,
    method: request.method,
    headers: request.headers,
    options: options,
    writeBody: (target) => _writeRequestBody(target, request.bodyResource),
    receive: (response, firstByteTimeout) {
      final input = WASIPreview2InputStream();
      exchange.pipeResponseBody(
        response,
        input,
        options,
        firstByteTimeout: firstByteTimeout,
      );
      return WASIPreview2HttpIncomingResponse(
        status: response.statusCode,
        headers: WASIHttpFields(
          entries: httpResponseHeaders(response.headers),
          mutable: false,
        ),
        body: WASIPreview2HttpIncomingBody(
          input,
          trailers: _responseTrailers(response),
          onDrop: exchange.cancel,
        ),
      );
    },
  );
}

final class _NativeHttpExchange extends NativeHttpExchange {
  StreamSubscription<List<int>>? _responseSubscription;
  WASIPreview2InputStream? _responseInput;
  Timer? _responseTimeout;
  bool _responseDone = false;

  void pipeResponseBody(
    io.HttpClientResponse response,
    WASIPreview2InputStream input,
    WASIHttpRequestOptions? options, {
    required Duration? firstByteTimeout,
  }) {
    final betweenBytesTimeout = NativeHttpTransport.duration(
      options?.betweenBytesTimeout,
    );
    _responseInput = input;
    final subscription = response.listen(
      (chunk) {
        if (isCancelled || _responseDone) {
          return;
        }
        _cancelResponseTimeout();
        input.append(chunk);
        if (betweenBytesTimeout != null) {
          _armResponseTimeout(betweenBytesTimeout);
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        if (isCancelled || _responseDone) {
          return;
        }
        _responseDone = true;
        _cancelResponseTimeout();
        _responseInput = null;
        _responseSubscription = null;
        input.fail(httpTransportError(error));
      },
      onDone: () {
        if (isCancelled || _responseDone) {
          return;
        }
        _responseDone = true;
        _cancelResponseTimeout();
        _responseInput = null;
        _responseSubscription = null;
        input.close();
      },
      cancelOnError: true,
    );
    if (_responseDone) {
      return;
    }
    _responseSubscription = subscription;
    if (isCancelled) {
      _stopResponse('internal-error');
    } else if (firstByteTimeout != null) {
      _armResponseTimeout(firstByteTimeout);
    }
  }

  @override
  void cancelResponse() {
    if (!_responseDone) _stopResponse('internal-error');
  }

  void _armResponseTimeout(Duration duration) {
    _cancelResponseTimeout();
    _responseTimeout = Timer(duration, () {
      if (isCancelled || _responseDone) {
        return;
      }
      _responseDone = true;
      _stopResponse('HTTP-response-timeout');
    });
  }

  void _cancelResponseTimeout() {
    _responseTimeout?.cancel();
    _responseTimeout = null;
  }

  void _stopResponse(String error) {
    _cancelResponseTimeout();
    final input = _responseInput;
    _responseInput = null;
    input?.fail(error);
    final subscription = _responseSubscription;
    _responseSubscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel());
    }
  }
}

Future<WASIHttpResult<void>> _writeRequestBody(
  io.HttpClientRequest request,
  WASIPreview2HttpOutgoingBody? body,
) async {
  if (body == null) {
    return const WASIHttpResult<void>.ok(null);
  }
  try {
    await for (final chunk in body.chunks) {
      if (chunk.isNotEmpty) {
        request.add(chunk);
      }
    }
    final result = await body.done;
    if (!result.isOk) {
      return result;
    }
    if (body.trailers != null) {
      return const WASIHttpResult<void>.error(_trailersUnsupportedError);
    }
    return result;
  } on Object {
    return const WASIHttpResult<void>.error('internal-error');
  }
}

WASIPreview2HttpFutureTrailers? _responseTrailers(
  io.HttpClientResponse response,
) {
  if (!responseDeclaresTrailers(response)) return null;
  return WASIPreview2HttpFutureTrailers.completed(
    const WASIHttpResult<WASIHttpFields?>.error(_trailersUnsupportedError),
  );
}

const String _trailersUnsupportedError = 'HTTP-protocol-error';
